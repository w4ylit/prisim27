---
name: bitchord-port
description: Conventions for porting BitChord-iOS (GPL-3.0) UI into this iOS 15 app — licensing, layout floor, which donor surfaces replace ours, iOS 15 API shims, donor token mapping, and the CI rule (Codemagic only, never GitHub Actions).
---

# BitChord port conventions

## Vision (north star — 2026-12-17 interview, binding)

- The goal: **a beautiful YT Music client and a beautiful offline player** — "something like BitChord".
- **Rebuild, don't patch.** Prism27 is a template only: the base app feels slow, so the new app is created fresh (its own folder, own XcodeGen `project.yml`, own Codemagic workflow) and proven Prism27 modules (MusicEngine offline playback, ArtworkCache, HairlineSlider, lyric panel, themes) are salvaged into it as a foundation. Prism27 stays intact as reference.
- Stage order: **more BitChord UI first** (donor screens fitted to ogSE) → **YT Music streaming foundation** (InnerTube, ported from the donor) → **Google sign-in later** (anonymous first).
- Offline = **local files + BitChord-style downloads + BitChord's cache** (port the donor's Downloads/cache when reached).
- Browse design = **BitChord's screens, fitted and adjusted for 320×568**.

## Licensing (hard rule)

- Donor: `maanya145/BitChord-iOS` (GPL-3.0). Importing its code is allowed **only because this app is personal use, never distributed**. If distribution ever starts, the whole app must go GPL-3.0 with source.
- Every file containing ported donor code carries the attribution header used in `Sources/LyricsPanel.swift`.
- Simple-Lyrics (`AFcoder10`) and sweet-lyrics-ios remain **study-only** — never copy code from them.

## Scope decisions (binding)

- Port as much donor UI as fits, including library/search chrome.
- Lyrics: **line-timed only** — layout, motion and line highlighting OK; no word-sync sweep, no provider chain.
- Layout floor: every change targets iPhone ogSE 4-inch (320×568).
- The full player matches the user's Apple Music screenshot exactly (no Music Haptics label), except where the port explicitly replaces a surface.

## What the port keeps — do not "fix" these toward the donor

- Scrubber + volume: Apple-exact hairline, small always-visible thumb — never a big SwiftUI Slider circle.
- Mini bar: Apple Music iOS 27 / Musyonchez shape.
- `PlayerBackgrounds`, `ArtworkCache` crossfade, `AppleMusicTrackRow` — ours; donor `SongRow` needs song-menu/swipe-to-queue infra we don't have.
- Lyrics styles `.mornye` and `.simple` stay as built; only `.apple` renders the ported panel.
- Artwork radius 14 in the player, sleep timer in the ellipsis menu, our queue sheet.

## Donor → our token mapping

- **Typeface** (donor @375pt): display 34 / headline 22 bold / titleLarge 20 bold / title 16 semibold / body 16 / label 12 semibold. We use explicit pt sizes: headline→22 bold, titleLarge→20 bold, title→16 semibold, titleSmall & body→15, label→15 semibold (donor `BrowseFont` uses system text styles: title2.bold, title3.bold, body.semibold, subheadline, subheadline.semibold).
- **Browse metrics**: gutter 16, artCorner 8 (shelf cards use 12), rowDividerInset 76 (= our container 16 + row divider 62), shelfCardWidth 150 (ours 132/138 for 4-inch), cardSpacing 14, shelfBottom 26.
- **Lyrics panel** (@375 → scaled): synced 34/41 heavy → 29pt + 3pt vertical pad at 320; gutter 30 → player 20 + row 6; followTop 30→26; edgeFade 28→24; falloffAlpha [1, 0.8, 0.7, 0.58, 0.46]; falloffBlur [0, 1, 1, 1.7, 2.4]; browsingAlpha 0.8; unsungAlpha 0.45; plainAlpha 0.95; glowAlpha 0.62 radius 10; motion curve `timingCurve(0.41, 0, 0.12, 0.99)` 400 ms; LyricFollow jump/glide(run-up)/staged spring(0.5, 1)/shortEase 200 ms.
- **Colors**: donor accentRed `FA2D48` ≈ our `theme.accent` / `.appleMusicRed`.
- **Player controls** (donor): skip glyph 36 / play 50, press disc white 0.12 + scale 0.86 on spring(0.3, 0.6); BottomGlyph 21 medium, lit = white 1 + white/0.2 disc vs 0.75 unlit; Pill height 44 white/0.12, divider 1×44 white/0.2; PillSegment 19 medium width 52, lit bg white/0.14; filter pills corner 12, 15 semibold, padding 12×6, spacing 8, selected = inverted (primary fill / background text).

## iOS 15 floor (shims proven in `Sources/LyricsPanel.swift`)

- `@Observable` → `ObservableObject` / `@Published`
- two-param and `initial:` `onChange` → one-param `onChange` / `onAppear`
- `withAnimation(completionCriteria:)` → `asyncAfter`
- `contentMargins(.top, for: .scrollContent)` → `UIScrollView.contentInset` via responder-chain probe (`ScrollViewTopInset`)
- `.smooth` → `.spring(response: 0.5, dampingFraction: 1)`
- `onGeometryChange` → `GeometryReader` + `PreferenceKey`
- Avoid or shim: `TimelineView`, `onScrollGeometryChange`, `SpatialTapGesture`, `UnitCurve.bezier`, `symbolEffect`, `.contentTransition(.symbolEffect)`
- Display-link clock: `CADisplayLink` with a weak target class, no `MainActor.assumeIsolated`

## Fetching donor sources (no clone needed)

```
curl -s "https://api.github.com/repos/maanya145/BitChord-iOS/git/trees/main?recursive=1" -o /tmp/bc_tree.json
curl -s "https://api.github.com/repos/maanya145/BitChord-iOS/contents/<path>" \
  | python3 -c "import sys,json,base64;d=json.load(sys.stdin);open('/tmp/bc_<name>','wb').write(base64.b64decode(d['content']))"
```

Paths live under `App/BitChord/...` (e.g. `App/BitChord/Features/NowPlaying/PlayerControls.swift`, `App/BitChord/Features/Browse/SearchRows.swift`). The contents API is the proven route; paginate tree listings instead of piping to `head`.

## Workflow

- Branch `arena/e562bc96-prisim27`. Procedure per turn: `git fetch origin` → `git reset origin/arena/e562bc96-prisim27` → verify → commit → push. Never merge, never force-push.
- **CI: Codemagic only.** Never trigger, monitor, or rerun GitHub Actions (`gh run …`). When a push needs build verification, tell the user which commits to check — the user runs Codemagic.
- No local Swift toolchain: validate with brace/paren balance and symbol-existence greps before committing.
- Per-feature Settings switches; re-invite interviews before starting new work.

## Port status

- **New app (the goal vehicle):** scaffolded at `Prism/` — target and display name **Prism**, own XcodeGen `project.yml`, own Codemagic workflow `prism-ipa` (push-triggered; `prism27-ipa` demoted to manual-only). Shell first: Home/Search/Library/Downloads tabs, donor tokens (`Theme.swift`), inline nav titles, honest placeholders. Next: salvage Prism27 modules (MusicEngine, ArtworkCache, HairlineSlider, lyrics panel), then donor screens fitted to ogSE, then InnerTube.
- **Template (Prism27):** stages 1–3 pushed (`ec777de` lyrics, `7b1499e` player, `f95c1ce` search/browse), CI error fixed in `e8e35da` — kept as reference, no longer the development target.

## Phase: iOS 15 shim port (decided 2026-12-17)

The user chose the most aggressive option on all four calls:

1. **Base** — shim: vendor BitChord's own code into Prism and back-port it to
   iOS 15 (BitChord requires iOS 17; the ogSE target caps at 15.8, so a literal
   fork is impossible).
2. **Player** — BitChord's player detail for detail (the earlier
   Apple-Music-exact binding is retired).
3. **Navigation** — everything pushes inside each tab's stack; no modal browsing.
4. **Engine** — port BitChord's playback modules first.

### How the shim works
- `tools/donor_import.py <module> --source <BitChordKit/Sources>` vendors a
  module into `Prism/Donor/<Module>/`: drops cross-module imports (one target),
  strips `@Observable`/`@ObservationIgnored`/`import Observation`, maps
  `Duration`→`CompatDuration`, `ContinuousClock`→`CompatClock`,
  `Task.sleep(for:)`→`Task.sleep(compat:)`, and reports untranslated surface.
- `Prism/Compat/` holds the shims: CompatClock, NSLocking.withLock (86 donor
  call sites), no-op ObservationRegistrar, SwiftUI back-fills
  (`onValueChange`, `compatibleSpring`, `.compatibleSmooth`,
  `presentationBackgroundCompat`, `symbolEffectCompat`, `hapticCompat`).
- Vendored so far: BitChordCore, PlaybackQueue, PlaybackPolicy — 51 files,
  11.1k lines, Foundation-only. **Not yet wired to the UI.**
- `@Observable` classes arrive as plain classes: SwiftUI observes through our
  own `ObservableObject` bridges, never the donor registrar.

### Rules
- Never reintroduce `LyricFrameClock` or a viewport-height gate in `follow()`.
- Never auto-open the player on a track tap; the mini bar is the way in.
- One build check at a time: the user runs Codemagic; never GitHub Actions.
