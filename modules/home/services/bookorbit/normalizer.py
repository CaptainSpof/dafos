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

import hashlib
import html
import io
import json
import os
import re
import sys
import unicodedata
import urllib.error
import urllib.request
import zipfile
from pathlib import Path

LOCKS = ("genres", "tags")
SERIES_LOCKS = ("title", "subtitle", "seriesName", "seriesIndex")
SERIES_INDEX = re.compile(r"^\d+(?:\.\d+)?$")
# "Tome 4", "T4", "Livre 2", "Book 3". "Volume N" is left alone: split French volumes keep it in their title.
TOME = re.compile(r"\b(tome|t|livre|book)\.?\s*\d+\b", re.IGNORECASE)


def key(name):
    """Case-, accent- and space-insensitive form of a name, for alias lookup."""
    s = name.replace("\u2019", "'")
    s = unicodedata.normalize("NFKD", s).encode("ascii", "ignore").decode().lower()
    return re.sub(r"\s+", " ", s).strip()


class Rules:
    def __init__(self, raw):
        self.genres = raw["genres"]
        # Themes are tags too; only the theme pass hands them out on its own.
        self.themes = raw["themes"]
        self.theme_hints = raw.get("themeHints", {})
        # A theme listed here needs one of these genres on the book: "Fantasy urbaine" on a thriller is a model slip.
        self.theme_genres = raw.get("themeGenres", {})
        # Changing any of these re-runs the theme pass over the whole library.
        self.themes_version = hashlib.sha256(
            json.dumps(
                [self.themes, self.theme_hints, self.theme_genres], sort_keys=True
            ).encode()
        ).hexdigest()[:12]
        self.chars_per_page = raw.get("charsPerPage", 1750)
        self.tags = raw["tags"] + self.themes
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

    def download(self, file_id):
        req = urllib.request.Request(
            f"{self.base}/books/files/{file_id}/download",
            headers={"X-Api-Key": self.api_key},
        )
        with urllib.request.urlopen(req, timeout=300) as r:
            return r.read()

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


def words(text):
    return set(re.findall(r"[a-z0-9]+", key(text or "")))


def llm_json(endpoints, prompt):
    """The JSON object the first reachable endpoint answers, or None if none did."""
    for endpoint in endpoints:
        url, model = endpoint.split("|")
        body = {
            "model": model,
            "messages": [{"role": "user", "content": prompt}],
            "format": "json",
            "stream": False,
            "think": False,
            "options": {"temperature": 0, "num_predict": 1500},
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
        print(f"  llm {model}: {answer}")
        return answer if isinstance(answer, dict) else {}
    return None


def ask_llm(endpoints, rules, book, raw_names):
    """Allowed genres and tags for one book, from the first endpoint that answers. None if none did."""
    prompt = (
        "Tu classes un livre dans une bibliothèque personnelle.\n"
        f"Genres autorisés (0 à {rules.max_genres}, du plus au moins pertinent) : {json.dumps(rules.genres, ensure_ascii=False)}\n"
        "Un genre ne s'applique que s'il décrit vraiment le livre. « Essai & récit » est réservé à la non-fiction "
        "(essai, biographie, témoignage) ; « Classique » aux œuvres anciennes reconnues comme classiques, jamais à un livre récent ; « Jeunesse & YA » aux livres "
        "écrits pour enfants ou adolescents. Un roman de littérature générale contemporaine n'a aucun genre : renvoie alors une liste vide.\n"
        f"Tags autorisés (0 ou plus, seulement s'ils s'appliquent clairement) : {json.dumps(rules.tags, ensure_ascii=False)}\n"
        'Réponds uniquement en JSON : {"genres": [...], "tags": [...]}, avec des noms copiés exactement depuis ces listes.\n\n'
        f"Titre : {book['title']}\n"
        f"Auteurs : {', '.join(a['name'] for a in book.get('authors') or [])}\n"
        f"Année de publication : {book.get('originalPublishedYear') or book.get('publishedYear') or 'inconnue'}\n"
        f"Genres et sujets donnés par la source : {', '.join(raw_names) or 'aucun'}\n"
        f"Résumé : {strip_html(book.get('description'))[:1500] or 'aucun'}\n"
    )
    answer = llm_json(endpoints, prompt)
    if answer is None:
        return None
    genres = rules.order([g for g in answer.get("genres") or [] if g in rules.genres])
    tags = sorted({t for t in answer.get("tags") or [] if t in rules.tags})
    return genres, tags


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


def needs_title_cleanup(title, series):
    """A tome number, or the series name next to the tome's own title."""
    return bool(TOME.search(title)) or (
        key(series) in key(title) and key(series) != key(title)
    )


def provider_series(api, book_id):
    """(name, index) BookOrbit's providers give for a book, without writing anything."""
    try:
        meta = (
            api.call("POST", f"/books/{book_id}/refresh-metadata?preview=true").get(
                "metadata"
            )
            or {}
        )
    except (urllib.error.URLError, OSError, ValueError) as e:
        print(f"  provider lookup failed: {e}")
        return None, None
    name, index = meta.get("seriesName"), str(meta.get("seriesIndex") or "")
    return (name, index) if name and SERIES_INDEX.match(index) else (None, None)


def fix_series(api, endpoints, summary, author_series, series_names, dry_run):
    """Series and title of one book. Returns (done, notes): done False means retry next run."""
    book = api.call("GET", f"/books/{summary['id']}")
    locks = set(book.get("lockedFields") or [])
    if {"title", "seriesName"} <= locks:
        return True, []
    title, subtitle = book.get("title") or "", book.get("subtitle") or ""
    memberships = book.get("seriesMemberships") or []
    name = memberships[0]["seriesName"] if memberships else None
    index = memberships[0].get("seriesIndex") if memberships else None
    authors = [a["name"] for a in book.get("authors") or []]
    notes = []

    if not name:
        found, index = provider_series(api, book["id"])
        if not found:
            return True, []  # not part of a series as far as the providers know
        name = next((s for s in series_names if key(s) == key(found)), None)
        mine = sorted({s for a in authors for s in author_series.get(a, ())})
        if not name and mine:
            answer = llm_json(
                endpoints,
                f"Un fournisseur range le livre « {title} » de {', '.join(authors)} dans la série « {found} ».\n"
                f"Séries de cet auteur déjà présentes dans la bibliothèque : {json.dumps(mine, ensure_ascii=False)}.\n"
                "Les noms de séries sont souvent traduits, sans ressemblance littérale : « The Wheel of Time » est « La Roue du temps », « The Expanse » reste « The Expanse ». Si l'une des séries de la bibliothèque est la même série (y compris traduite), renvoie son nom exact, sinon null.\n"
                'Réponds uniquement en JSON : {"serie": "..." ou null}',
            )
            if answer is None:
                return False, []
            name = answer.get("serie") if answer.get("serie") in mine else None
        if not name:
            name = found
            notes.append(f"série « {found} » prise chez le fournisseur, à vérifier")

    # Same spelling as a series already in the library, straight apostrophes.
    name = next(
        (s for s in series_names if key(s) == key(name)), name.replace("\u2019", "'")
    )

    if needs_title_cleanup(title, name):
        answer = llm_json(
            endpoints,
            f"Ce livre est le tome {index or '?'} de la série « {name} ».\n"
            f"Titre actuel : « {title} ». Sous-titre : « {subtitle or 'aucun'} ».\n"
            "Donne le titre propre de ce tome seul, tel qu'il est publié : sans le nom de la série, "
            "sans « tome N », sans numéro (garde le nom de la série seulement si le tome porte ce même titre). Si le titre actuel n'est que le nom de la série et le numéro, "
            "le vrai titre est souvent le sous-titre.\n"
            'Réponds uniquement en JSON : {"titre": "..."}',
        )
        if answer is None:
            return False, []
        new = str(answer.get("titre") or "").strip()
        # Only words already on the book: the model may tidy the title, never invent one.
        if (
            new
            and words(new) <= words(f"{title} {subtitle} {name}")
            and not needs_title_cleanup(new, name)
        ):
            if key(new) == key(subtitle):
                subtitle = ""
            title = new
        else:
            notes.append(f"titre « {title} » à vérifier")

    rest = memberships[1:]
    series = [{"seriesName": name, "seriesIndex": index}] + [
        {"seriesName": m["seriesName"], "seriesIndex": m.get("seriesIndex")}
        for m in rest
    ]
    metadata = {"title": title, "subtitle": subtitle, "seriesMemberships": series}
    print(
        f"#{book['id']} {book.get('title')!r} / {book.get('subtitle')!r} / {memberships[:1]} -> {title!r} / {subtitle!r} / {name} #{index}"
    )
    if not dry_run:
        api.call(
            "PATCH",
            f"/books/{book['id']}/metadata-and-locks?syncFileWrite=true",
            {"metadata": metadata, "lockedFields": sorted(locks | set(SERIES_LOCKS))},
        )
    return True, [f"{title} : {n}" for n in notes]


def provider_genres(api, book_id):
    """Readers' genres and shelves from Hardcover and Goodreads ("Vampires", "Magic"…), or []."""
    names = []
    try:
        ids = (
            api.call("POST", f"/books/{book_id}/refresh-metadata?preview=true").get(
                "metadata"
            )
            or {}
        )
        for provider, field in (
            ("hardcover", "hardcoverId"),
            ("goodreads", "goodreadsId"),
        ):
            if ids.get(field):
                found = (
                    api.call(
                        "GET",
                        f"/metadata-fetch/lookup?provider={provider}&id={ids[field]}",
                    )
                    or {}
                )
                names += [g for g in found.get("genres") or [] if g not in names]
    except (urllib.error.URLError, OSError, ValueError, AttributeError) as e:
        print(f"  provider genres failed: {e}")
    return names


def tag_themes(api, endpoints, rules, summary, dry_run):
    """Adds descriptive theme tags to one book, never removes any. False means retry next run."""
    book = api.call("GET", f"/books/{summary['id']}")
    if {"Essai & récit", "Informatique"} & set(book.get("genres") or []):
        return True  # themes describe fiction
    tags = list(book.get("tags") or [])
    genres = set(book.get("genres") or [])
    hints = "\n".join(f"- {t} : {h}" for t, h in rules.theme_hints.items())
    readers = provider_genres(api, book["id"])

    def allowed(t):
        return (
            t in rules.themes
            and t not in tags
            and (t not in rules.theme_genres or genres & set(rules.theme_genres[t]))
        )

    # A readers' genre the alias table maps to a theme ("Vampires", "Epic Fantasy") is taken as is.
    trusted = [t for t in rules.map_names(readers)[1] if allowed(t)]
    series = ", ".join(
        f"{m['seriesName']} #{m.get('seriesIndex') or '?'}"
        for m in book.get("seriesMemberships") or []
    )
    answer = llm_json(
        endpoints,
        "Tu ajoutes des tags descriptifs à un livre d'une bibliothèque personnelle, pour retrouver les livres "
        "par thème : créatures (vampires, dragons…), système de magie, univers, cadre, sous-genre.\n"
        f"Tags thématiques autorisés : {json.dumps(rules.themes, ensure_ascii=False)}\n"
        f"Précisions sur certains tags :\n{hints}\n"
        "Choisis au plus 4 tags, seulement ceux qui sont centraux et certains pour ce livre ou sa série, "
        "d'après ce que tu sais de l'œuvre et le résumé. Aucun tag vaut mieux qu'un tag douteux. "
        "Pour chaque tag, cite en quelques mots ce qui le justifie dans l'œuvre.\n"
        'Réponds uniquement en JSON : {"tags": [{"tag": "...", "preuve": "..."}]}, avec des noms copiés exactement depuis la liste.\n\n'
        f"Titre : {book['title']}\n"
        f"Auteurs : {', '.join(a['name'] for a in book.get('authors') or [])}\n"
        f"Série : {series or 'aucune'}\n"
        f"Genres : {', '.join(book.get('genres') or []) or 'aucun'}\n"
        f"Tags actuels : {', '.join(tags) or 'aucun'}\n"
        f"Genres et étagères des lecteurs (Hardcover, Goodreads) : {', '.join(readers) or 'aucun'}\n"
        f"Résumé : {strip_html(book.get('description'))[:1500] or 'aucun'}\n",
    )
    if answer is None:
        return False
    picked = [
        t.get("tag") if isinstance(t, dict) else t for t in answer.get("tags") or []
    ]
    added = [t for t in picked if allowed(t) and t not in trusted][:4]
    # A second, closed question per tag: the 12B model invents themes in the open list
    # (robots in Hunger Games) but rarely confirms them when asked one at a time.
    verified = []
    for t in added:
        check = llm_json(
            endpoints,
            f"Dans « {book['title']} » de {', '.join(a['name'] for a in book.get('authors') or [])}"
            f"{f' (série {series})' if series else ''}, est-il vrai que ce tag décrit un élément central de l'œuvre : "
            f"« {t} »{f' ({rules.theme_hints[t]})' if t in rules.theme_hints else ''} ? "
            'Réponds uniquement en JSON : {"vrai": true ou false}',
        )
        if check is None:
            return False
        if check.get("vrai") is True:
            verified.append(t)
    added = (trusted + verified)[:6]
    if added:
        print(f"#{book['id']} {book['title']}: + {added}")
        if not dry_run:
            api.call(
                "PATCH",
                f"/books/{book['id']}/metadata-and-locks?syncFileWrite=true",
                {
                    "metadata": {"tags": sorted(tags + added)},
                    "lockedFields": book.get("lockedFields") or [],
                },
            )
    return True


def count_pages(api, rules, summary):
    """Page count from the file itself: epub text at the library's calibrated characters per
    page, a comic's image count. None when there is no such file or it cannot be read."""
    files = {f.get("format"): f for f in summary.get("files") or []}
    try:
        epub = files.get("epub") or files.get("kepub")
        if epub:
            n = 0
            with zipfile.ZipFile(io.BytesIO(api.download(epub["id"]))) as z:
                for name in z.namelist():
                    if re.search(r"\.x?html?$", name, re.IGNORECASE):
                        text = re.sub(
                            r"(?is)<(script|style|head)\b.*?</\1>",
                            " ",
                            z.read(name).decode("utf-8", "ignore"),
                        )
                        n += len(strip_html(text))
            return max(1, round(n / rules.chars_per_page)) if n else None
        if "cbz" in files:
            with zipfile.ZipFile(io.BytesIO(api.download(files["cbz"]["id"]))) as z:
                return (
                    sum(
                        1
                        for n in z.namelist()
                        if re.search(r"\.(jpe?g|png|webp|gif)$", n, re.IGNORECASE)
                    )
                    or None
                )
    except (urllib.error.URLError, OSError, zipfile.BadZipFile) as e:
        print(f"  #{summary['id']} page count failed: {e}")
    return None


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
    state_dir = os.environ.get("STATE_DIR", ".")
    state_file = os.path.join(state_dir, "alerted.json")
    checked_file = Path(state_dir, "series-checked.json")
    try:
        checked = set(json.loads(checked_file.read_text()))
    except (OSError, ValueError):
        checked = set()
    try:
        alerted = set(json.loads(Path(state_file).read_text()))
    except (OSError, ValueError):
        alerted = set()

    books = list(api.all_books())
    dirty = [
        b for b in books if not rules.is_clean(b.get("genres") or [], b.get("language"))
    ]
    print(f"{len(dirty)} book(s) to normalize{' (dry run)' if dry_run else ''}")
    stuck = {}
    for summary in dirty:
        reason = normalize_book(api, rules, endpoints, summary, dry_run)
        if reason:
            print(f"#{summary['id']} {summary['title']}: {reason}")
            stuck[str(summary["id"])] = f"{summary['title']} : {reason}"

    # Series and titles, once per book: a book with no series stays without one until edited by hand.
    author_series, series_names = {}, set()
    for b in books:
        for m in b.get("seriesMemberships") or []:
            series_names.add(m["seriesName"])
            for a in b.get("authors") or []:
                author_series.setdefault(a, set()).add(m["seriesName"])
    todo = [b for b in books if str(b["id"]) not in checked]
    print(f"{len(todo)} book(s) to check for series and title")
    for summary in todo:
        done, notes = fix_series(
            api, endpoints, summary, author_series, series_names, dry_run
        )
        for n in notes:
            stuck[f"{summary['id']}:{n}"] = n
        if done:
            checked.add(str(summary["id"]))
    if not dry_run:
        os.makedirs(state_dir, exist_ok=True)
        checked_file.write_text(json.dumps(sorted(checked)))

    # Theme tags, once per book. GPU model only: the CPU fallback guesses themes badly, and a
    # wrong theme would stick since the book is never looked at again.
    themes_file = Path(state_dir, "themes-checked.json")
    try:
        state = json.loads(themes_file.read_text())
        themed = (
            set(state["ids"]) if state.get("version") == rules.themes_version else set()
        )
    except (OSError, ValueError, AttributeError, KeyError):
        themed = set()  # also the pre-version list format: those books are tagged again
    todo = [b for b in books if str(b["id"]) not in themed]
    print(f"{len(todo)} book(s) to tag with themes")
    failures = 0
    for summary in todo:
        if not tag_themes(api, endpoints[:1], rules, summary, dry_run):
            # One bad answer skips the book (retried next run); three in a row means the model is down.
            failures += 1
            if failures == 3:
                break
            continue
        failures = 0
        themed.add(str(summary["id"]))
        if (
            not dry_run
        ):  # saved as it goes: the first pass over the library takes a while
            os.makedirs(state_dir, exist_ok=True)
            themes_file.write_text(
                json.dumps({"version": rules.themes_version, "ids": sorted(themed)})
            )

    # Page counts the books lack, worked out from their own file. A book whose file gives
    # nothing is tried again each run; the download is cheap next to the LLM passes.
    missing = [
        b for b in books if not b.get("pageCount") and b.get("status") == "present"
    ]
    print(f"{len(missing)} book(s) without a page count")
    for summary in missing:
        pages = count_pages(api, rules, summary)
        if pages:
            print(f"#{summary['id']} {summary['title']}: {pages} pages")
            if not dry_run:
                api.call(
                    "PATCH",
                    f"/books/{summary['id']}/metadata-and-locks",
                    {
                        "metadata": {"pageCount": pages},
                        "lockedFields": summary.get("lockedFields") or [],
                    },
                )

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

    # One alert per thing to check by hand; "no LLM reachable" retries silently next hour.
    new = {
        i: m for i, m in stuck.items() if i not in alerted and m.endswith("à vérifier")
    }
    if new and not dry_run:
        alert(webhook, "BookOrbit : métadonnées à vérifier", "\n".join(new.values()))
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
    assert key("L\u2019antre des louves") == key("L'Antre des louves")
    assert TOME.search("La Reine celte, tome 1") and TOME.search(
        "Héritage Tome 4 L'Héritage"
    )
    assert not TOME.search("La Voie des Rois, volume 1") and not TOME.search("Hotel 42")
    assert needs_title_cleanup(
        "La Reine celte, tome 1. Le Rêve de l'aigle", "La reine celte"
    )
    assert not needs_title_cleanup(
        "L'Héritage", "L'Héritage"
    ) and not needs_title_cleanup("Brisingr", "L'Héritage")
    assert words("L'Héritage") <= words("Héritage Tome 4 L'Héritage")
    assert rules.map_names(["Vampires", "Epic Fantasy"])[1] == [
        "Fantasy épique",
        "Vampires",
    ]
    assert not set(rules.themes) & set(rules.genres)
    assert "Vampires" in rules.map_names(["Vampires", "Paranormal"])[1]
    assert len(rules.themes_version) == 12
    print("self-test ok")


if __name__ == "__main__":
    main()
