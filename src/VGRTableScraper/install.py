#!/usr/bin/env python3
"""Install the scraped sermon library into every profile the app reads.

``main.py books`` writes ``data/books/table.json``. The app never reads that path: it opens
``<profile>/local/the_table.json`` — the development build through ``dev-profile`` (see
``selectProfile`` in ``src/main.cpp``), a build run out of ``dist/`` through
``dist/dev-profile``, and an installed app through ``%LOCALAPPDATA%/bps``. This is the one
step that puts a single scrape into all of them, so the profiles cannot drift apart (they
did: a repaired library in one, the scrape in another, and the letters appearing in only
one of them).

Per profile it:

* copies the library already there to ``the_table.json.bak`` (the app's own backup name);
* replaces the books with the scrape's, keeping only the ``notes`` / ``highlights`` the
  profile had — a scraper knows nothing about those, and losing them is not a refresh;
* writes the scrape's undated book (``Unfiled``: the Church Age Book chapters, which carry
  no date code) under the name the app has always shown, ``Church Age Book``.

Run it after a scrape, then restart the app (the library is read once at boot):

    .venv/Scripts/python.exe src/VGRTableScraper/install.py               # every profile
    .venv/Scripts/python.exe src/VGRTableScraper/install.py --dry-run     # report only
    .venv/Scripts/python.exe src/VGRTableScraper/install.py --target D:/x/local/the_table.json

Close the app first: a running instance keeps the file it opened at boot, and a profile it
writes on the way out (a note, a highlight) would land on top of the installed copy.
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]                       # the checkout root
DEFAULT_SOURCE = HERE / "data" / "books" / "table.json"

# The scrape names the undated (Church Age Book) sermons' book "Unfiled"; the app has always
# called it this, and citations ("Church Age Book - Introduction") depend on the name.
CAB_NAME = "Church Age Book"
UNDATED = "Unfiled"

# Top-level keys a profile owns that a scrape cannot speak for.
KEEP_FROM_PROFILE = ("notes", "highlights")


def profile_targets() -> list[Path]:
    """Every library the app can read from this checkout, newest source first."""
    targets = [
        ROOT / "dev-profile" / "local" / "the_table.json",        # the build/ dev app
        ROOT / "dist" / "dev-profile" / "local" / "the_table.json",  # a build run from dist/
    ]
    local_app_data = os.environ.get("LOCALAPPDATA")
    if local_app_data:
        targets.insert(0, Path(local_app_data) / "bps" / "the_table.json")   # an installed app
    return targets


def name_undated_book(doc: dict) -> str:
    """Call the undated book ``Church Age Book`` again. Returns a note for the log."""
    books = doc.get("books") or []
    undated = [b for b in books if str(b.get("id") or "") == UNDATED or str(b.get("name") or "") == UNDATED]
    if not undated:
        return "undated book already named"
    if any(str(b.get("id") or "") == CAB_NAME for b in books):
        return f"left {UNDATED} alone ({CAB_NAME} already present)"
    for book in undated:
        book["id"] = CAB_NAME
        book["name"] = CAB_NAME
    return f"{UNDATED} -> {CAB_NAME}"


def counts(doc: dict) -> tuple[int, int, int, int]:
    books = doc.get("books") or []
    chapters = [c for b in books for c in (b.get("chapters") or [])]
    verses = sum(len(c.get("verses") or []) for c in chapters)
    suffixed = sum(1 for c in chapters if _suffixed(str(c.get("title") or "")))
    return len(books), len(chapters), verses, suffixed


def _suffixed(title: str) -> bool:
    """'0813A The Resurrection...' -> True; '0412 Faith...' -> False."""
    head = title.split(" ", 1)[0]
    return len(head) > 4 and head[:-1].isdigit() and head[-1].isalpha()


def install(source: Path, target: Path, dry_run: bool) -> str:
    """Write one profile's library. Returns 'changed', 'unchanged' or 'failed'."""
    try:
        library = json.loads(source.read_text(encoding="utf-8"))
    except Exception as exc:                      # noqa: BLE001 - one report, no traceback
        print(f"FAILED {target}: cannot read {source} ({exc})")
        return "failed"
    if library.get("schema") != 1 or not library.get("books"):
        print(f"FAILED {target}: {source} is not a schema-1 library with books")
        return "failed"

    doc = {"schema": 1, "books": library["books"]}
    note = name_undated_book(doc)

    had: dict = {}
    if target.exists():
        try:
            had = json.loads(target.read_text(encoding="utf-8"))
        except Exception:                         # noqa: BLE001 - a broken profile is replaced, not trusted
            had = {}
    kept = [k for k in KEEP_FROM_PROFILE if isinstance(had.get(k), list) and had[k]]
    for key in kept:
        doc[key] = had[key]

    books, chapters, verses, suffixed = counts(doc)
    payload = json.dumps(doc, ensure_ascii=False, separators=(",", ":"))
    before = target.stat().st_size if target.exists() else 0
    same = False
    if target.exists():
        try:
            same = target.read_text(encoding="utf-8") == payload
        except Exception:                         # noqa: BLE001
            same = False

    action = "unchanged" if same else ("would write" if dry_run else "written")
    if not same and not dry_run:
        target.parent.mkdir(parents=True, exist_ok=True)
        if target.exists():
            shutil.copy2(target, target.with_name(target.name + ".bak"))
        target.write_text(payload, encoding="utf-8")
    backup = (f" | backup {target.name}.bak" if (not same and not dry_run and target.exists()) else "")
    print(f"{action}: {target}")
    print(f"    {books} books | {chapters} chapters | {verses} paragraphs | {suffixed} suffixed codes"
          f" | {len(payload) / 1e6:.1f} MB (was {before / 1e6:.1f}) | {note}"
          + (f" | kept {', '.join(kept)}" if kept else "")
          + backup)
    return "unchanged" if same else "changed"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Copy the scraped sermon library into every profile the app reads.")
    parser.add_argument("--from", dest="source", default=str(DEFAULT_SOURCE),
                        help=f"scraped library to install (default: {DEFAULT_SOURCE})")
    parser.add_argument("--target", action="append", default=None,
                        help="a profile library to write instead of the discovered ones "
                             "(repeatable, e.g. for a portable install)")
    parser.add_argument("--dry-run", action="store_true", help="report what would change, write nothing")
    args = parser.parse_args(argv)

    source = Path(args.source)
    if not source.exists():
        print(f"no scraped library at {source} — run 'main.py books' first")
        return 1
    targets = [Path(t) for t in args.target] if args.target else profile_targets()

    print(f"installing {source}")
    changed = 0
    failed = 0
    for target in targets:
        outcome = install(source, target, args.dry_run)
        if outcome == "failed":
            failed += 1
        elif outcome == "changed":
            changed += 1
    verb = "would change" if args.dry_run else "changed"
    print(f"{verb} {changed} of {len(targets)} profile(s)"
          + (f"; {failed} failed" if failed else ""))
    if not args.dry_run and changed:
        print("restart the app: the library is read once at boot")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
