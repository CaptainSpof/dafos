#!/usr/bin/env python3
"""Commit flake.lock, listing every input that changed since the last commit.

Run by hand after `nix flake update` (or scripts/update-inputs.sh). The body
mimics the one `nix flake update --commit-lock-file` writes.

Usage: scripts/commit-lock.py [-n]   (-n: print the message, commit nothing)
"""

import json
import os
import subprocess
import sys
from datetime import UTC, datetime

TITLE = "chore(flake.lock): bump"


def inputs(lock):
    """Map input path -> locked node, or the target path of a `follows`."""
    found, seen = {}, set()

    def walk(name, prefix):
        if name in seen:
            return
        seen.add(name)
        for key, ref in lock["nodes"][name].get("inputs", {}).items():
            path = (*prefix, key)
            if isinstance(ref, list):
                found[path] = "/".join(ref)
            else:
                found[path] = lock["nodes"][ref]["locked"]
                walk(ref, path)

    walk(lock["root"], ())
    return found


def urls(refs):
    """Let nix turn locked attributes into flake URLs."""
    expr = 'map builtins.flakeRefToString (builtins.fromJSON (builtins.getEnv "REFS"))'
    out = subprocess.run(
        ["nix", "eval", "--impure", "--json", "--expr", expr],
        env={**os.environ, "REFS": json.dumps(refs)},
        check=True,
        stdout=subprocess.PIPE,
    ).stdout
    return json.loads(out)


def changes(old, new):
    old, new = inputs(old), inputs(new)
    paths = sorted(p for p in old.keys() | new.keys() if old.get(p) != new.get(p))
    nodes = [
        side[p] for p in paths for side in (old, new) if isinstance(side.get(p), dict)
    ]
    url = iter(urls(nodes) if nodes else [])

    def describe(ref):
        if isinstance(ref, str):
            return f"follows '{ref}'"
        text = f"'{next(url)}'"
        if "lastModified" in ref:
            date = datetime.fromtimestamp(ref["lastModified"], UTC)
            text += f" ({date:%Y-%m-%d})"
        return text

    lines = []
    for p in paths:
        # Same order as `nodes` above: old before new.
        before = describe(old[p]) if p in old else None
        after = describe(new[p]) if p in new else None
        name = "/".join(p)
        if after is None:
            lines.append(f"• Removed input '{name}'")
        elif before is None:
            lines.append(f"• Added input '{name}':\n    {after}")
        else:
            lines.append(f"• Updated input '{name}':\n    {before}\n  → {after}")
    return "\n".join(lines)


def main():
    os.chdir(os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
    head = subprocess.run(
        ["git", "show", "HEAD:flake.lock"], check=True, stdout=subprocess.PIPE
    ).stdout
    with open("flake.lock", "rb") as f:
        body = changes(json.loads(head), json.load(f))
    if not body:
        sys.exit("flake.lock: no input changed since the last commit")
    message = f"{TITLE}\n\nFlake lock file updates:\n\n{body}\n"
    if sys.argv[1:] == ["-n"]:
        print(message, end="")
    elif sys.argv[1:]:
        sys.exit(__doc__)
    else:
        # The pathspec keeps anything else that is staged out of the commit.
        done = subprocess.run(
            ["git", "commit", "-F", "-", "--", "flake.lock"],
            input=message.encode(),
            check=False,
        )
        sys.exit(done.returncode)


if __name__ == "__main__":
    main()
