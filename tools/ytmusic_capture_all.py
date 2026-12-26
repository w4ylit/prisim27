#!/usr/bin/env python3
"""Capture every answer the artist, album and search parsers read, in one run, unattended.

Runs anywhere with internet access and Python 3 (it is used by the capture workflow on GitHub).
It finds its own ids: it searches for an artist, takes the artist's page from the answer, takes
an album id out of that page, and captures the home feed and both search filters.

Anonymous, the same request body the app sends. Every step is recorded in captures/REPORT.txt,
including the ones that failed, so a failed step is information rather than a silent gap.
"""

import json
import pathlib
import sys
import traceback

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import capture_ytmusic as cap  # noqa: E402  (shares the request body and the endpoint)

ARTIST_QUERY = sys.argv[1] if len(sys.argv) > 1 else "Nirvana"
OUT = cap.OUT_DIR
OUT.mkdir(parents=True, exist_ok=True)
report = []


def note(line: str) -> None:
    print(line)
    report.append(line)


def save(name: str, answer: dict) -> None:
    path = OUT / f"{name}.json"
    path.write_text(json.dumps(answer, indent=2, ensure_ascii=False), encoding="utf-8")
    note(f"OK    {name}.json ({path.stat().st_size} bytes)")


def walk_ids(node, prefix: str, found: list) -> None:
    """Every browseId that starts with `prefix`, in the order the answer gives them."""
    if isinstance(node, dict):
        for key, value in node.items():
            if key == "browseId" and isinstance(value, str) and value.startswith(prefix):
                if value not in found:
                    found.append(value)
            else:
                walk_ids(value, prefix, found)
    elif isinstance(node, list):
        for value in node:
            walk_ids(value, prefix, found)


def step(name: str, fn):
    try:
        return fn()
    except Exception as error:  # record and carry on: one missing answer should not hide the rest
        note(f"FAIL  {name}: {type(error).__name__}: {error}")
        return None


def search(query, params):
    body = cap.body_for("search", type("A", (), {"target": query, "params": params})())
    return cap.fetch("search", body)


def browse(browse_id: str) -> dict:
    body = cap.body_for("browse", type("A", (), {"target": browse_id})())
    return cap.fetch("browse", body)


def main() -> int:
    note(f"query: {ARTIST_QUERY!r}")

    # 1. The search, with the filter written as the service documents it.
    found_search = step("search (==)", lambda: search(ARTIST_QUERY, "EgWKAQIIAWoKEAkQBRAKEAMQBA=="))
    if found_search:
        save("search-songs-correct", found_search)

    # 2. The same search with the filter escaped, as the app currently sends it.
    escaped = step("search (%3D%3D)", lambda: search(ARTIST_QUERY, "EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D"))
    if escaped:
        save("search-songs-escaped", escaped)

    # 3. The artist: the first channel id in the search answer.
    artists: list = []
    walk_ids(found_search or {}, "UC", artists)
    artist_id = artists[0] if artists else None
    note(f"artist id: {artist_id or 'none found in the search answer'}")

    if artist_id:
        artist = step("artist page", lambda: browse(artist_id))
        if artist:
            save("artist", artist)
            # 4. An album, from the artist's own page: the first MPREb_ id in it.
            albums: list = []
            walk_ids(artist, "MPREb_", albums)
            album_id = albums[0] if albums else None
            note(f"album id: {album_id or 'none found on the artist page'}")
            if album_id:
                album = step("album page", lambda: browse(album_id))
                if album:
                    save("album", album)

    # 5. The home feed, for the Home parser.
    home = step("home feed", lambda: browse("FEmusic_home"))
    if home:
        save("home", home)

    (OUT / "REPORT.txt").write_text("\n".join(report) + "\n", encoding="utf-8")
    note("done; see captures/REPORT.txt")
    # Exit 0 even with failures: the report and whatever was captured are the result.
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception:
        traceback.print_exc()
        sys.exit(1)
