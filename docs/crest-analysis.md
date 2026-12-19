# Crest 1.1.9 — static analysis

Read with `tools/ipa/machosurvey.py` from the sideload IPA (6.2 MB, decrypted).
No decompilation: bundle layout, Mach-O structures, symbol names and string
literals. Everything below is a fact from the binary unless it says otherwise.

## Identity

| | |
|---|---|
| Bundle | `com.johndie.crest` 1.1.9 (1) |
| Minimum iOS | **15.0** |
| Built with | **SDK 27.1** (main), **15.0** (UI dylib) |
| Architectures | arm64, decrypted |
| Extensions | `CrestWidget.appex` |
| URL scheme | `crest:` |
| Background | `audio`; file sharing on; `arm64` required |
| Fonts | **Barlow Semi Condensed** (Bold/Medium/SemiBold), **DotGothic16** |

Two dylibs carry the app: `Crest` (2.0 MB, Objective-C++ core) and
`libCrestUI.dylib` (9.4 MB, **Swift, 20,515 Swift symbols**). The UI is Swift and
the audio core is C++ — the same split Prism would need if it ever adopts FFmpeg.

## What it is

**An offline player. There is no streaming source in the binary at all** — no
`youtubei`, no `jiosaavn`, no `saavn`. Every URL is metadata or scrobbling:

```
itunes.apple.com/search        artwork + metadata fallback
coverartarchive.org            front-1200 / front-250 artwork
musicbrainz.org/ws/2           release-group metadata
lrclib.net/api                 synced lyrics
genius.com/search              lyrics fallback (scraped)
ws.audioscrobbler.com          Last.fm scrobbling   (#AUDIOSCROBBLER/1.1)
api.listenbrainz.org/1         ListenBrainz scrobbling
jond-ie.github.io/crest-skins  downloadable UI skins
```

That is the whole network surface. Crest is the *other half* of what Prism wants
to be, and it is entirely local-file work.

## Dependencies, from its own `Licenses.txt`

| Library | Version | Purpose (their words) |
|---|---|---|
| FFmpeg | 7.1 | decode-only, **dynamic** `libcrestff.dylib`, replaceable — the LGPL-safe arrangement we sketched for Prism |
| libopus / libogg / opusfile | 1.5.2 / 1.3.5 / 0.12 | Opus and Ogg |
| TagLib | 2.0.2 | **tag editing** (not reading) |
| Signsalsmith Stretch + Linear | MIT | "time-stretching for Automix tempo matching" |
| utfcpp | 4.0.5 | Unicode |

## Features visible in strings and symbols

**Playback** — gapless; crossfade (*inside albums only*); **Automix** ("mixes
songs like a DJ, matching tempo and level"); tempo with optional pitch lock
(`AVAudioUnitTimePitch`); Bit-Perfect mode (tempo and EQ off: "the song plays
untouched"); ReplayGain track/album from tags; bass/treble; balance; stereo
width (mono→wider); mono toggle; volume limit; sleep timer (minutes, end of
track, **end of chapter**); bookmarks; chapters for `.m4b`.

**Formats** — FFmpeg decode brings DSD ("DSD file: iOS only plays PCM, so it's
converted"), APE/WavPack/TAK, Opus, and **CUE sheets** (`#cue`, `cueStart`,
`cueEnd` — one file, many tracks).

**A database** — its own SQLite schema:

```sql
analysis (path, duration, start, end, outro, loudness, peak, waveform, …)
scrobble_queue (…)      -- offline scrobbles, flushed later
```

`analysis` is the interesting table: **per-track loudness, peak, intro/outro
points and a waveform blob, precomputed and cached.** That is what feeds the
waveform scrubber, the ReplayGain fallback and Automix.

**Library** — folders, playlists, smart playlists ("any smart playlist can be a
shelf"), custom tag marks, sort tags (`ALBUMSORT`, `ARTISTSORT`), MusicBrainz
IDs, compilation handling, import that reports per-file outcomes ("%lu files
added. %lu couldn't be copied").

**UI** — a `Look` model with *normalised shelves* (reorderable home sections),
**downloadable skins** from a JSON index, and player layouts where "Minimal has
Shuffle and Repeat in its row; the other layouts…" and "Skip swaps Shuffle and
Repeat for back 15 and forward 30 seconds". `CRWaveformScrubber` is an
Objective-C class, so the scrubber predates the Swift UI.

## What Prism should take, in order

1. **Waveform scrubber.** Their defining detail, and it needs no new dependency:
   a peak array per track, cached. Prism's scrubber is a hairline; a waveform
   under the same hairline is the difference between "clean" and "alive".
   *Adopted in this tranche as data (`WaveformAnalyzer` → `player.waveform`).*
2. **ReplayGain.** `REPLAYGAIN_TRACK_GAIN` / `_ALBUM_GAIN` live in Vorbis comments,
   which `FlacTags` already parses. A gain value and a peak make loudness honest.
3. **A precomputed analysis cache.** Loudness + waveform + intro/outro, written
   once per track. It is the substrate for three features at once.
4. **Bit-Perfect mode.** A switch that turns off EQ, tempo and crossfade so the
   output is the file. Prism's engine already has the pieces; it needs the mode.
5. **CUE + chapter splitting.** `cueStart`/`cueEnd` as sub-track boundaries. This
   is how audiobooks and live albums stay one file.
6. **Scrobble queue.** Write locally, flush later — the same shape as our
   `CachedStreams` idea: never lose data on a flaky network.

## What Prism should not copy

- **Skins.** Beautiful, and a maintenance sink. Fixed design system, done well.
- **Genius scraping.** HTML scraping breaks; LRCLIB is enough.
- **The Objective-C++ core.** It is why they can do DSD and CUE. Prism's
  AVAudioEngine core is simpler and sufficient until DSD is a real requirement —
  at which point FFmpeg arrives as a *dynamic* dylib, exactly as Crest does it.

## The one number worth remembering

Their UI dylib was built against **SDK 15.0** while the core used **27.1**, and
the deployment target stayed 15.0. An iOS 15 app does not need a 15-era
toolchain; it needs a 15-era API surface. That is the same rule Prism follows.
