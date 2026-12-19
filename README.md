# Prism 27

A personal SwiftUI app that makes Apple Music look like the iOS 27 Music app on older devices — built for an iPhone 6s, minimum **iOS 15**.

> This project was written with AI assistance by someone who doesn't code. It's a personal project, but you're free to build on it (see [License](#license)).
>
> Note: Prism 27 does **not** modify the Apple Music app itself (that's not possible on iOS) — it's a separate player/remote for your Apple Music library.

## Features

- iOS 27-style Library, Search, mini player, and full now-playing screen
- Playlists, albums (Recently Added), and songs browsing
- Shuffle, repeat, scrubbing, and queue-aware next/previous
- Time-synced lyrics from [LRCLIB](https://lrclib.net) — fetched **only when you open the lyrics view**
- Works with your existing Apple Music library (subscription not required for locally stored songs)

## Privacy

- Your library is read locally through the MediaPlayer framework. **Nothing in your library leaves the device.**
- Lyrics: when you tap the lyrics button, the song's title, artist, album, and duration are sent to the public LRCLIB API (`lrclib.net`) to look up lyrics. No other data is sent, and no requests are made while you're not viewing lyrics.

## Building from source

Requirements: macOS with Xcode 14+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
xcodegen generate
open Prism27.xcodeproj
```

Select a simulator or your device and Run. Grant Apple Music access when prompted.

## Installing on a device (sideloading)

The GitHub Actions workflow (**Actions → "Build Prism 27 IPA" → latest run → `Prism27-IPA` artifact**) produces an **unsigned** IPA, so it can't be installed directly. Use a sideloading tool:

- [AltStore](https://altstore.io/) (requires a computer running AltServer; free Apple ID accounts expire every 7 days and must be refreshed)
- [SideStore](https://side.store/) (refreshes on-device, no computer after setup)
- Sideloadly

You can also just run the project from Xcode with your own Apple ID (free personal signing works for 7 days).

## Tests

Unit tests cover the lyric parsing/timing logic:

```sh
xcodegen generate
xcodebuild test -project Prism27.xcodeproj -scheme Prism27 -destination 'platform=iOS Simulator,name=iPhone 16'
```

CI runs the test suite on every push and pull request, and publishes the unsigned IPA only after tests pass.

## Alternative CI: Codemagic

If GitHub's macOS runners are unavailable (they have recurring capacity outages), the repo also ships a [`codemagic.yaml`](codemagic.yaml) that runs the exact same pipeline on Codemagic's free cloud Macs:

1. Sign up at [codemagic.io](https://codemagic.io) with GitHub — free plan includes 500 macOS minutes per month.
2. Add the `w4ylit/prisim27` repository; Codemagic detects `codemagic.yaml` automatically.
3. Start the **Build Prism 27 IPA** workflow (runs on every push). Download `Prism27.ipa` from the build page's **Artifacts** section — straight to your phone's browser if you like.

## License

[MIT](LICENSE)
