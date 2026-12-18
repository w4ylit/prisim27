# YouTube Music clients surveyed (Dec 2026)

Evaluating candidate bases for Prism's streaming half. **Constraint: iPhone SE 1st gen
(320×568) caps at iOS 15.8**, so deployment target is the first filter, not features.

## Verdict

| Repo | What it is | License | iOS floor | Swift | Shape | Usable as base? |
|---|---|---|---|---|---|---|
| `SwiftyMedia/Trop` | YTM client, ad-free stream, SponsorBlock, multi-provider lyrics, downloads, EQ | GPL-3.0 | **26.0** | 5 | 195 files, own `.xcodeproj` | No |
| `LaskyWolf/WoofMusic` | Fork of Trop | GPL-3.0 | **26.0** | 5 | as Trop | No |
| `Visxoz/Lily-ios` | Gapless, Automix, downloads, lyrics, EQ, multi-account, Discord RP | GPL-3.0 | **26.0** | **6.0** | 738 files + `YTMKit` package (`YTMCore`/`YTMAudio`/`YTMPlayback`) | No (best *architecture* reference) |
| `Ivorisnoob/iKoda` | YTM + YouTube in one app, Liquid Glass | GPL-3.0 | **26.0** | **6.0** | 192 files + `KodaCore` package | No |
| `btopn/Kaset-iOS` | Port of macOS Kaset; plays DRM through a hidden `WKWebView` + Premium | **none** | **26.0** | 5.9 | 185 files, XcodeGen (`project.yml`) | No — and unlicensed, so not copyable |
| `Hisame1119/ytm-lyrics-ios` | Lyrics-focused client | MIT | — | — | **Flutter + Rust** (224 `.dart`, 388 `.rs`, 3 `.swift`) | No (not a SwiftUI app) |
| `cosmictaserdev-creator/Convx` | YTM client, Liquid Glass UI, Automix, Listen Together | GPL-3.0 | — | — | **Kotlin / Android** (558 MB) | No (design reference only) |
| `leptos-null` gist | "Writing an iOS YouTube Music client" — reverse-engineering notes | — | — | — | Prose, not code | **Yes, as the InnerTube primer** |

**Every iOS repo here targets iOS 26.** Each is further from the ogSE floor than BitChord
(iOS 17, Swift 5.10), which stays the only realistic donor — and its Foundation-only core
(`BitChordCore`, `PlaybackQueue`, `PlaybackPolicy`) is already vendored in `Prism/Donor/`.

## What the ecosystem agrees on

Six independent clients converge on the same three layers, which is the useful part:

1. **InnerTube** — the internal `youtubei/v1` API (browse, search, next, player), with the
   web client context. Same shape in Trop, Lily, iKoda, BitChord.
2. **Stream resolution** — either direct (InnerTube `player` + a PO token, enables caching
   and offline) or via a hidden `WKWebView` playing DRM (Kaset; Premium account, simple, but
   no offline). Prism needs offline, so the direct path is ours.
3. **Lyrics** — LRCLIB is the common fallback; Trop adds Musixmatch/Netease/Kugou/Genius;
   Prism stays on the standing rule: embedded first, LRCLIB fallback, line-timed only.

## Consequences for Prism

- **Keep iOS 15.** None of these projects can run on the target device, so their code is
  read-only inspiration; their *screen designs and feature lists* are the deliverable.
- **Keep BitChord as the port source** (iOS 17 → iOS 15 is a downport; iOS 26 → iOS 15 is a
  rewrite, and Swift 6 strict-concurrency packages make it worse).
- **Copy no code from Kaset** (no license). GPL-3.0 sources remain personal-use only, per the
  standing decision.
- **Steal the feature list, not the code**: SponsorBlock, gapless, Automix-style transitions,
  EQ, multi-account, per-provider lyrics, download queue with conflict handling.

## Reading order for the streaming foundation

1. The gist (`gist.github.com/leptos-null/5ae739d2a561f5d1910fd9af3bb8a945`) — endpoints,
   auth, and how the iOS client is put together.
2. `Prism/Donor/` (BitChord's queue + policy) — the engine already in the tree.
3. `Lily-ios/Packages/YTMKit` — the cleanest module split to imitate: core (API) / audio /
   playback, with the audio layer knowing nothing about YouTube.
