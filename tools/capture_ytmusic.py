#!/usr/bin/env python3
"""Capture real YouTube Music responses, so the iOS parsers can be tested against them.

Why this exists: the artist, album and search parsers in Prism/App/Streaming were written
against the shape of the answer as remembered, and the tests were written against fixtures
shaped like that memory. Neither is a real answer. A capture is.

Anonymous by design: no cookies, no account, no login. The request body is the same one the
app sends (WEB_REMIX client, en/US), so what comes back is what the app gets.

Usage (Python 3.8+, standard library only):

  python3 tools/capture_ytmusic.py browse UCxxxxxxxxxxxxxxxxxxxxxx artist-nirvana
  python3 tools/capture_ytmusic.py browse MPREb_xxxxxxxxxxxxx      album-nevermind
  python3 tools/capture_ytmusic.py browse FEmusic_home             home
  python3 tools/capture_ytmusic.py search "nirvana"                search-songs --params EgWKAQIIAWoKEAkQBRAKEAMQBA==
  python3 tools/capture_ytmusic.py browse UCxxxx artist-nirvana --dry-run   # print the body, send nothing

Output goes to captures/<name>.json, which is git-ignored. Share the files, not the folder.
Add --pretty to write indented JSON that is easier to read.
"""

import argparse
import json
import pathlib
import sys
import urllib.error
import urllib.request

# The public web key the music.youtube.com bundle ships. The app uses the same one, from
# Prism/App/Streaming/InnerTube.swift. If it stops working, the bundle has rotated it: look in
# the page source of music.youtube.com for "INNERTUBE_API_KEY".
API_KEY = "AIzaSyAO_FJ2SlqU8Q4STEHLGCilw_Y9_11qcW8"
CLIENT_VERSION = "1.20261213.16.00"  # cosmetic per the app's own note; bump if the service objects
ENDPOINT = "https://music.youtube.com/youtubei/v1/{kind}?key=" + API_KEY
USER_AGENT = (
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 "
    "(KHTML, like Gecko) Version/17.0 Safari/605.1.15"
)
OUT_DIR = pathlib.Path(__file__).resolve().parent.parent / "captures"


def body_for(kind: str, args: argparse.Namespace) -> dict:
    body = {
        "context": {
            "client": {
                "clientName": "WEB_REMIX",
                "clientVersion": CLIENT_VERSION,
                "hl": "en",
                "gl": "US",
            }
        }
    }
    if kind == "browse":
        body["browseId"] = args.target
    else:
        body["query"] = args.target
        if args.params:
            # Sent exactly as given. The app sends its filters as `%3D`-escaped text; this tool
            # does not change them, so a capture can show whether the service accepts that form.
            body["params"] = args.params
    return body


def fetch(kind: str, body: dict) -> dict:
    data = json.dumps(body).encode("utf-8")
    request = urllib.request.Request(
        ENDPOINT.format(kind=kind),
        data=data,
        method="POST",
        headers={
            "Content-Type": "application/json",
            "Origin": "https://music.youtube.com",
            "User-Agent": USER_AGENT,
        },
    )
    with urllib.request.urlopen(request, timeout=20) as response:
        return json.loads(response.read().decode("utf-8"))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="kind", required=True)

    browse = sub.add_parser("browse", help="a page: artist (UC...), album (MPREb_...), home (FEmusic_home)")
    browse.add_argument("target", help="the browseId")
    browse.add_argument("name", help="output file name, without .json")

    search = sub.add_parser("search", help="a search query")
    search.add_argument("target", help="the query text")
    search.add_argument("name", help="output file name, without .json")
    search.add_argument("--params", default=None, help="the filter, as the service expects it")

    for command in (browse, search):
        command.add_argument("--dry-run", action="store_true", help="print the request body and stop")
        command.add_argument("--pretty", action="store_true", help="write indented JSON")

    args = parser.parse_args()
    kind = "browse" if args.kind == "browse" else "search"
    body = body_for(kind, args)

    if args.dry_run:
        print(json.dumps(body, indent=2))
        print(f"would POST to {ENDPOINT.format(kind=kind)[:60]}…")
        return 0

    try:
        answer = fetch(kind, body)
    except urllib.error.HTTPError as error:
        print(f"HTTP {error.code} from the service. The body was not saved.", file=sys.stderr)
        return 2
    except urllib.error.URLError as error:
        print(f"Could not reach the service: {error.reason}", file=sys.stderr)
        return 3

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    path = OUT_DIR / f"{args.name}.json"
    path.write_text(json.dumps(answer, indent=2 if args.pretty else None, ensure_ascii=False), encoding="utf-8")
    print(f"saved {path} ({path.stat().st_size} bytes)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
