# YouTube Music JSON: what we need captured

The artist, album and search parsers in `Prism/App/Streaming/` were written from memory of the
service's answers, and their tests use fixtures shaped like that memory. Until a real answer is
checked, we do not know whether those parsers read it. This brief is the request for the real ones.

## What to run (on any computer with Python 3.8+, no install needed)

From the repository root, run each line. Each writes a file into `captures/`.

```
python3 tools/capture_ytmusic.py browse UC<an artist's channel id>  artist-<name> --pretty
python3 tools/capture_ytmusic.py browse MPREb_<an album's browse id> album-<name> --pretty
python3 tools/capture_ytmusic.py browse FEmusic_home               home --pretty
python3 tools/capture_ytmusic.py search "<an artist name>"          search-songs --params "EgWKAQIIAWoKEAkQBRAKEAMQBA==" --pretty
python3 tools/capture_ytmusic.py search "<an artist name>"          search-songs-escaped --params "EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D" --pretty
```

- **Artist and album ids:** open the artist or album on music.youtube.com. The artist's id is in
  the address bar after `channel/` (starts with `UC`). For an album, use any album id that starts
  with `MPREb_`.
- **Pick a big artist** (one with 10+ songs, several albums and singles), so the page has every
  shelf the parser must handle.
- The last two lines compare the search filter written correctly (`==`) against the escaped
  form the app currently sends (`%3D%3D`). Both are needed to settle which one the service takes.

## What to send back

- The files in `captures/`. They are git-ignored on purpose. Send them by a private channel,
  not by pushing them.
- Each capture is anonymous: no login, no cookies. Do not add any.
- If a run prints `HTTP 4xx` or `HTTP 5xx`, send the printed line too.

## What we will do with them

1. Check each parser against the real file, field by field.
2. Turn each file into a test fixture, trimmed to the parts the parser reads.
3. Fix whatever the real answer shows is different.
