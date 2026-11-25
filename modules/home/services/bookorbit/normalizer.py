"""Bring BookOrbit genres, tags and languages back to the library's own list.

Providers and embedded epub subjects bring names like "SF", "Classics" or
"fr". Every book whose genres or language are not canonical is rewritten:
known names through the alias table in normalizer-rules.json, unknown ones
through a local LLM (Ollama) that picks among the allowed genres and tags.
Genres and tags are then locked so a later metadata fetch cannot undo it.

Environment: BOOKORBIT_URL, BOOKORBIT_API_KEY_FILE, RULES_FILE,
OLLAMA_ENDPOINTS ("url|model,url|model", tried in order), ALERT_WEBHOOK
(optional), STATE_DIR. Flags: --dry-run, --self-test.
"""

import html
import json
import os
import re
import sys
import unicodedata
import urllib.error
import urllib.request
from pathlib import Path

LOCKS = ("genres", "tags")


def key(name):
    """Case-, accent- and space-insensitive form of a name, for alias lookup."""
    s = unicodedata.normalize("NFKD", name).encode("ascii", "ignore").decode().lower()
    return re.sub(r"\s+", " ", s).strip()


class Rules:
    def __init__(self, raw):
        self.genres = raw["genres"]
        self.tags = raw["tags"]
        self.max_genres = raw["maxGenres"]
        self.alias = {}
        for canonical in self.genres:
            self.alias[key(canonical)] = canonical
        for tag in self.tags:
            self.alias[key(tag)] = "tag:" + tag
        for target, names in raw["aliases"].items():
            for n in names:
                self.alias[key(n)] = target
        self.drop = {key(n) for n in raw["drop"]}
        self.languages = {}
        for canonical, names in raw["languages"].items():
            self.languages[key(canonical)] = canonical
            for n in names:
                self.languages[key(n)] = canonical

    def is_clean(self, genres, language):
        return (
            0 < len(genres) <= self.max_genres
            and all(g in self.genres for g in genres)
            and self.language(language) == language
        )

    def map_names(self, names):
        """Split raw genre/tag names into (genres, tags, unknown) using the table alone."""
        genres, tags, unknown = [], [], []
        for n in names:
            k = key(n)
            target = self.alias.get(k)
            if target is None:
                if k not in self.drop:
                    unknown.append(n)
            elif target.startswith("tag:"):
                tags.append(target[4:])
            else:
                genres.append(target)
        return self.order(genres), sorted(set(tags)), unknown

    def order(self, genres):
        """Deduplicated, in the list's order, capped at maxGenres."""
        return [g for g in self.genres if g in genres][: self.max_genres]

    def language(self, value):
        return self.languages.get(key(value), value) if value else value


# --- BookOrbit API -----------------------------------------------------------


class Api:
    def __init__(self, base, api_key):
        self.base, self.api_key = base.rstrip("/"), api_key

    def call(self, method, path, body=None):
        req = urllib.request.Request(
            self.base + path,
            method=method,
            data=None if body is None else json.dumps(body).encode(),
            headers={"X-Api-Key": self.api_key, "Content-Type": "application/json"},
        )
        with urllib.request.urlopen(req, timeout=120) as r:
            text = r.read().decode()
            return json.loads(text) if text else None

    def all_books(self):
        page = 0
        while True:
            res = self.call(
                "POST",
                "/books/query",
                {
                    "sort": [{"field": "updatedAt", "dir": "desc"}],
                    "pagination": {"page": page, "size": 100},
                },
            )
            yield from res["items"]
            if len(res["items"]) < 100:
                return
            page += 1

    def empty_entities(self, kind):
        page = 1
        while True:
            res = self.call(
                "GET",
                f"/entity-manager/{kind}/browse?page={page}&pageSize=100&bookCount=empty",
            )
            yield from res["items"]
            if len(res["items"]) < 100:
                return
            page += 1


# --- Local LLM ---------------------------------------------------------------


def strip_html(text):
    return re.sub(
        r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", " ", text or ""))
    ).strip()


def ask_llm(endpoints, rules, book, raw_names):
    """Allowed genres and tags for one book, from the first endpoint that answers. None if none did."""
    prompt = (
        "Tu classes un livre dans une bibliothèque personnelle.\n"
        f"Genres autorisés (0 à {rules.max_genres}, du plus au moins pertinent) : {json.dumps(rules.genres, ensure_ascii=False)}\n"
        "Un genre ne s'applique que s'il décrit vraiment le livre. « Essai & récit » est réservé à la non-fiction "
        "(essai, biographie, témoignage) ; « Classique » aux œuvres reconnues comme classiques ; « Jeunesse & YA » aux livres "
        "écrits pour enfants ou adolescents. Un roman de littérature générale contemporaine n'a aucun genre : renvoie alors une liste vide.\n"
        f"Tags autorisés (0 ou plus, seulement s'ils s'appliquent clairement) : {json.dumps(rules.tags, ensure_ascii=False)}\n"
        'Réponds uniquement en JSON : {"genres": [...], "tags": [...]}, avec des noms copiés exactement depuis ces listes.\n\n'
        f"Titre : {book['title']}\n"
        f"Auteurs : {', '.join(a['name'] for a in book.get('authors') or [])}\n"
        f"Genres et sujets donnés par la source : {', '.join(raw_names) or 'aucun'}\n"
        f"Résumé : {strip_html(book.get('description'))[:1500] or 'aucun'}\n"
    )
    for endpoint in endpoints:
        url, model = endpoint.split("|")
        body = {
            "model": model,
            "messages": [{"role": "user", "content": prompt}],
            "format": "json",
            "stream": False,
            "options": {"temperature": 0},
        }
        req = urllib.request.Request(
            url.rstrip("/") + "/api/chat",
            data=json.dumps(body).encode(),
            headers={"Content-Type": "application/json"},
        )
        try:
            with urllib.request.urlopen(req, timeout=300) as r:
                answer = json.loads(json.loads(r.read())["message"]["content"])
        except (
            urllib.error.URLError,
            TimeoutError,
            OSError,
            ValueError,
            KeyError,
        ) as e:
            print(f"  llm {model}@{url} unavailable: {e}")
            continue
        genres = rules.order(
            [g for g in answer.get("genres") or [] if g in rules.genres]
        )
        tags = sorted({t for t in answer.get("tags") or [] if t in rules.tags})
        print(f"  llm {model}: {answer} -> genres={genres} tags={tags}")
        return genres, tags
    return None


# --- Run ---------------------------------------------------------------------


def alert(webhook, title, message):
    if not webhook:
        return
    body = json.dumps({"title": title, "message": message}).encode()
    req = urllib.request.Request(
        webhook, data=body, method="POST", headers={"Content-Type": "application/json"}
    )
    try:
        urllib.request.urlopen(req, timeout=10).close()
    except (urllib.error.URLError, OSError) as e:
        print(f"alert failed: {e}")


def normalize_book(api, rules, endpoints, summary, dry_run):
    """Rewrite one book. Returns None when done or nothing to do, else why it was left as is."""
    book = api.call("GET", f"/books/{summary['id']}")
    if not book.get("genres") and "genres" in (book.get("lockedFields") or []):
        return None  # left without a genre on purpose
    raw = list(book.get("genres") or []) + list(book.get("tags") or [])
    genres, tags, unknown = rules.map_names(raw)
    # Tags the book already carries stay; unknown names and an empty genre list go to the LLM.
    if unknown or not genres:
        llm = ask_llm(endpoints, rules, book, raw)
        if llm is None:
            return "aucun LLM joignable"
        genres = rules.order(genres + llm[0])
        tags = sorted(set(tags) | set(llm[1]))

    language = rules.language(book.get("language"))
    metadata = {"genres": genres, "tags": tags}
    if language != book.get("language"):
        metadata["language"] = language
    locks = sorted(set(book.get("lockedFields") or []) | set(LOCKS))
    print(
        f"#{book['id']} {book['title']}: {raw} {book.get('language')!r} -> {genres} {tags} {language!r}"
    )
    if not dry_run:
        api.call(
            "PATCH",
            f"/books/{book['id']}/metadata-and-locks?syncFileWrite=true",
            {"metadata": metadata, "lockedFields": locks},
        )
    return None if genres else "laissé sans genre, à vérifier"


def main():
    rules = Rules(json.loads(Path(os.environ["RULES_FILE"]).read_text()))
    if "--self-test" in sys.argv:
        return self_test(rules)
    dry_run = "--dry-run" in sys.argv
    api = Api(
        os.environ["BOOKORBIT_URL"],
        Path(os.environ["BOOKORBIT_API_KEY_FILE"]).read_text().strip(),
    )
    endpoints = [e for e in os.environ.get("OLLAMA_ENDPOINTS", "").split(",") if e]
    webhook = os.environ.get("ALERT_WEBHOOK")
    state_file = os.path.join(os.environ.get("STATE_DIR", "."), "alerted.json")
    try:
        alerted = set(json.loads(Path(state_file).read_text()))
    except (OSError, ValueError):
        alerted = set()

    dirty = [
        b
        for b in api.all_books()
        if not rules.is_clean(b.get("genres") or [], b.get("language"))
    ]
    print(f"{len(dirty)} book(s) to normalize{' (dry run)' if dry_run else ''}")
    stuck = {}
    for summary in dirty:
        reason = normalize_book(api, rules, endpoints, summary, dry_run)
        if reason:
            print(f"#{summary['id']} {summary['title']}: {reason}")
            stuck[str(summary["id"])] = f"{summary['title']} : {reason}"

    # Genres and tags emptied by the rewrites (or by hand) are dropped, the allowed ones kept.
    for kind, keep in (("genre", rules.genres), ("tag", rules.tags)):
        ids = [e["id"] for e in api.empty_entities(kind) if e["name"] not in keep]
        if ids:
            print(f"deleting {len(ids)} empty {kind}(s)")
            if not dry_run:
                api.call(
                    "POST",
                    f"/entity-manager/{kind}/bulk-delete",
                    {"entityIds": ids, "writeFiles": False},
                )

    # One alert per book left without a genre; "no LLM reachable" retries silently next hour.
    new = {
        i: m for i, m in stuck.items() if i not in alerted and m.endswith("à vérifier")
    }
    if new and not dry_run:
        alert(webhook, "BookOrbit : livres laissés sans genre", "\n".join(new.values()))
        os.makedirs(os.path.dirname(state_file) or ".", exist_ok=True)
        Path(state_file).write_text(json.dumps(sorted(alerted | set(new))))


def self_test(rules):
    g, t, u = rules.map_names(
        [
            "SF",
            "Classics",
            "Historical Fiction",
            "Science Fiction",
            "Fiction",
            "Dystopian",
            "Weird West",
        ]
    )
    assert g == ["Science-fiction", "Historique", "Classique"], g
    assert t == ["Dystopie"] and u == ["Weird West"], (t, u)
    assert rules.map_names(["fantasy épique", "Fantasy"])[0] == ["Fantasy"]
    assert (
        rules.language("fr") == "Français"
        and rules.language("ENG") == "English"
        and rules.language("Deutsch") == "Deutsch"
    )
    assert (
        rules.is_clean(["Fantasy"], "Français")
        and not rules.is_clean(["SF"], "Français")
        and not rules.is_clean([], "English")
    )
    assert (
        not rules.is_clean(["Fantasy"], "fr")
        and rules.is_clean(["Fantasy"], "Deutsch")
        and rules.is_clean(["Fantasy"], None)
    )
    print("self-test ok")


if __name__ == "__main__":
    main()
