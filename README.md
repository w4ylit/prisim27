# Prism

A personal iPhone music app for iOS 15 and later, built for an iPhone 6s first. It plays your local
music library and streams from YouTube Music, and shows lyrics in four styles.

> Personal project, built with AI assistance by someone who doesn't code. Use it, learn from it, or
> build on it, but check the licence notes below first.

**Branch:** `arena/e562bc96-prisim27`. It is a working branch, and it is not released. Some features
are still being ported or tuned, and the newest builds have not all been run on a device.

## Where the code is

| Path | What it is |
|---|---|
| `Prism/` | The app. `Prism/project.yml` generates `Prism.xcodeproj` with XcodeGen. |
| `Prism/App/` | The app code: `Core` (playback, library, downloads), `Lyrics`, `Player`, `Screens`, `Shell`, `Streaming`, `Design`. |
| `Prism/Compat/` | iOS 15 shims for newer Swift and SwiftUI APIs. |
| `Prism/Tests/` | Unit tests for the parsers and logic. |
| `Packages/` | Vendored Swift packages: `SwiftyTube`, `SwiftyJS`, `Opus`. |
| `docs/` | Notes, status, and design decisions. Start with `docs/STATUS.md`. |
| `Sources/`, `project.yml` (root) | The old Prism 27 template. Not the app, and not built by CI. |

`Prism/README.md` has the developer notes for the app itself.

## What it does

- **Library:** your local music, scanned from the app's Documents folder. Shows each file's codec, bit rate, and whether it is hi-res. Sort options and a grid view.
- **Streaming:** search, artist and album pages, Discover, and Home through YouTube Music. Sign-in is optional.
- **Player:** gapless queue, 10-band equaliser with presets, scrubbing, up next, and a marquee for long titles.
- **SponsorBlock:** skips sponsor segments in streamed tracks.
- **Downloads:** downloads for offline play, with an active-download row.
- **Lyrics:** several sources, including LRCLIB, LyricsPlus, BetterLyrics, Musixmatch, Netease, KuGou, and Genius. Lyrics are cached on the device. Four views: Plain, Apple, Trop, and Mornye. Mornye's style is copied from the Mornye app. Ad-libs appear under their line once it is sung, and instrumental breaks show dots.
- **Settings:** lyric source order, appearance, and dev options.

Not done yet: Discord Rich Presence (blocked: Discord's presence on iOS needs account linking that
has not been built), and a few Trop-style home features that need iOS 17.

## Privacy

- Local files are read on the device. They are not uploaded anywhere.
- Lyrics: when you open a lyrics view, the song title, artist, album, and duration are sent to the chosen lyrics providers to look up lyrics.
- Streaming: when you use YouTube Music features, requests go to YouTube Music. SponsorBlock sends the video ID to its API to get skip times.

## Building

You need a Mac with Xcode, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
cd Prism
xcodegen generate
open Prism.xcodeproj
```

To build for the simulator from the command line, run `./tools/verify.sh` from the repo root. Add
`--test` to run the unit tests too.

Installing on a device: the CI build makes an unsigned IPA. Sideload it with
[AltStore](https://altstore.io/), [SideStore](https://side.store/), or Sideloadly. Free Apple ID
signing expires every 7 days.

CI runs on GitHub Actions (`.github/workflows/build.yml`). A Codemagic pipeline is also in
`codemagic.yaml`. Both are sometimes blocked by runner capacity or by free minute limits.

## Licence and third-party code

The repository's `LICENSE` file is MIT. However, the app includes code taken from GPL-3.0 projects,
including Trop, BitChord-iOS, SwiftyMedia's SwiftyTube, and SwiftyJS. Those parts stay under GPL-3.0.
Check the licence terms before you distribute the app or reuse its code. The app notes list each
source, for example `Prism/README.md` and `Packages/SwiftyTube/README-PRISM.md`.
