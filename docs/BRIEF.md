# Prism — project brief and donor inventory

Everything a new agent (or a new session) needs to continue this project without
re-deriving decisions. Keep this file current.

---

## 1. The goal

A personal iPhone app: **a beautiful YouTube Music client and a beautiful offline
player, in one app.** BitChord's browse/library/player screens are the visual
target; Crest's offline hi-fi player is the functional target for local files.

Personal use only. The app is never distributed (confirmed again on 2026-12-18: *"i
will not be releasing this app anytime"*), which is what makes GPL-3.0
donor code usable.

## 2. Non-negotiable constraints

| Constraint | Value | Why |
|---|---|---|
| Device | iPhone SE 1st gen, **320×568 pt** | The user's actual phone; design at this width first, never "shrink later" |
| Deployment target | **iOS 15.0** (device caps at 15.8) | Every public YT Music client is iOS 26+; this is the whole reason the project is a port, not a fork |
| Toolchain | XcodeGen + `project.yml`; no checked-in `.xcodeproj` | Deterministic project files |
| Build loop | `tools/verify.sh` locally, or Codemagic | **Never GitHub Actions** — the user forbade it |
| Language | Swift 5.5+ / no strict concurrency mode | Swift 6 packages cannot be downported cheaply |
| Dependencies | None, except vendored donor code | No SPM packages; avoids iOS floor and audit problems |

**Forbidden APIs (all iOS 16/17+):** `NavigationStack`, `@Observable`,
`@Bindable`, `Duration`, `ContinuousClock`, `Task.sleep(for:)`, `onChange`
two-parameter form, `contentMargins`, `onGeometryChange`, `symbolEffect`,
`contentTransition`, `scrollBounceBehavior`, `presentationBackground`,
`presentationDetents`, `sensoryFeedback`, `containerRelativeFrame`, `Tab`,
`.smooth`. Use `Prism/Compat/` equivalents instead.

## 3. Standing behavioural rules (learned from real bugs)

1. **Never auto-open the player when a track is tapped.** A tap plays in place;
   the dock reflects it; the user taps the dock to expand.
2. **The player is a card that rises over the shell, not a `fullScreenCover`.**
   A cover stacked over a sheet is what left the app shrunk with dead buttons.
3. **Pull-to-close must work on the grab band, the handle, and the artwork** —
   but never on the scrubber or a lyric/queue scroll view.
4. **Lyrics are line-timed only.** No word sweep, no provider chain: embedded
   metadata → LRC/plain in tags → LRCLIB. Never reintroduce a frame clock
   (`LyricFrameClock`) or a `viewportHeight > 0` gate in the follow logic.
5. **Browsing pushes** inside each tab's navigation stack. No modal for albums,
   playlists or artists; sheets are for pickers and actions only.
6. **Formats are honest.** Only claim codecs actually decodable
   (FLAC/ALAC/WAV/AIFF/CAF/MP3/AAC). DSD/APE/WavPack/TAK require FFmpeg and are
   not claimed until it is vendored.
7. Play lists at their **native sample rate**; never resample silently.
8. Every track surface shows the **real technical readout**: codec, resolution,
   bitrate, and a HI-RES badge above CD.

## 4. Current architecture (branch `arena/e562bc96-prisim27`)

```
Prism/
  App/            ← the shipping app (built from zero; this is the base)
    PrismApp.swift
    Core/         LocalLibrary · LocalPlayer · AppState · Formatting ·
                  ColorExtraction (Trop) · EqualizerPresets (Trop)
    Design/       Theme tokens · Components
    Shell/        RootShell · TabBar · MiniDock
    Screens/      Home · Library · Search · Settings
    Player/       NowPlayingView
  Compat/         iOS 15 shims: CompatDuration/CompatClock, Task.sleep(compat:),
                  NSLocking.withLock, no-op ObservationRegistrar, SwiftUI back-fills
  Donor/          Vendored BitChordKit: BitChordCore, PlaybackQueue, PlaybackPolicy
                  (51 files, 11.1k lines, Foundation-only, NOT yet wired)
  Legacy/         The previous Prism27-derived UI. EXCLUDED from the build.
  Tests/          Host-less logic tests (Formatting + EqualizerPresets)
docs/BRIEF.md          ← the standing brief (read first)
docs/STATUS.md         ← coordination: locks, ownership, work queue
docs/ytmusic-clients-survey.md
tools/donor_import.py  ← vendoring codemod
tools/verify.sh        ← one-command build + deduplicated error list
```

**Engine state:** `AVAudioEngine` → `AVAudioUnitEQ` (10 bands) → mixer, queue,
shuffle, repeat, frame-offset seek, 0.2 s clock, `MPNowPlayingInfo`, remote
commands, interruption handling, `.playback` session with background audio.

**Next, in order:** (1) compile the current tree and fix the error list;
(2) wire the donor queue/policy into `LocalPlayer` (crossfade, autoplay, sleep
timer); (3) restore the lyrics panel on the new player; (4) Downloads + cache;
(5) InnerTube streaming foundation, anonymous first.

## 5. Donor inventory — what is actually usable

### Usable as code (with attribution)

| Repo | License | iOS floor | Take |
|---|---|---|---|
| `maanya145/BitChord-iOS` | GPL-3.0 | 17.0 | **Primary donor.** Queue/policy/core already vendored; lyrics panel, player, browse screens are the port source |
| `SwiftyMedia/Trop` | GPL-3.0 | 26.0 | Small portable pieces: artwork palette ✅ imported, EQ presets ✅ imported; also `KeychainStorage`, `SponsorBlockIntegration`, lyric providers |
| `Visxoz/Lily-ios` | GPL-3.0 | 26.0 | **Best architecture reference**: `YTMCore` / `YTMAudio` / `YTMPlayback` split. Portable bits: `ArtworkPalette`, `EqualiserBands`, `Keychain`, `SponsorBlock` |
| `Hisame1119/ytm-lyrics-ios` | **MIT** | — | Most permissive donor available; Flutter + Rust. The Rust innertube/lyrics crate is the cleanest licensing-wise, but unusable from Swift today |
| `Ivorisnoob/iKoda` | GPL-3.0 | 26.0 | Design reference (Liquid Glass); `KodaCore` package shape |
| `cosmictaserdev-creator/Convx` | GPL-3.0 | Android | Design reference only: Automix, Listen Together, Liquid Glass language; 1.7k stars |
| `LaskyWolf/WoofMusic` | GPL-3.0 | 26.0 | Fork of Trop — no extra value |

### Reference only — do not copy code

| Repo | Why not |
|---|---|
| `btopn/Kaset-iOS` | **No license.** Usable now only because of the 2026-12-18 personal-use decision below — study it, do not ship it |
| `Jond-ie/crest` | Closed source; release repo only. Product spec + the public FFmpeg 7.1 / TagLib 2.0.2 build recipe |
| `leptos-null` gist | Prose, not code — the InnerTube primer |
| `f728743/AppleMusicStylePlayer` (MIT) | Player layout study |
| `AFcoder10/Simple-Lyrics` (GPL-3) | Lyrics study |
| sweet-lyrics-ios (AGPL) | Study only — AGPL obligations are not worth it |

### The streaming decision (already made)

Two known approaches: direct InnerTube stream resolution + PO token (enables
**downloads and cache**, breaks when YouTube changes) or DRM through a hidden
`WKWebView` with a Premium account (simple, **no offline**). Prism needs offline,
so it takes the first.

## 6. Build discipline

- One build at a time. The user runs Codemagic (free tier, 500 min/month) or
  `tools/verify.sh` on a Mac; **the agent never uses GitHub Actions**.
- When a log arrives, fix **the whole error list** in one pass, not the first item.
- Vendor in tranches: `tools/donor_import.py <module> --source <BitChordKit/Sources>`,
  then confirm it compiles before adding the next module.
- Validate what can be validated without a compiler: balanced delimiters, duplicate
  top-level type declarations against `Donor/`, YAML parse, grep for forbidden APIs.
- Commit messages explain *why*; never force-push, never merge a PR unasked.

---

## 7. Handoff prompts

### 7.1 The "new base" prompt (use this to start a fresh agent)

> **Do not build on Prism27, and do not extend the old Prism27-derived UI.** It was slow and
> buggy, and continuing to patch it means fixing something broken instead of building something
> new. This project has already moved off it: the shipping app is a fresh tree under
> `Prism/App/`, and every file inherited from Prism27 sits in `Prism/Legacy/`, **excluded from
> the build**, kept only as reference.
>
> What survives from before, deliberately: `Prism/Compat/` (iOS 15 shims) and `Prism/Donor/`
> (BitChord's `BitChordCore` / `PlaybackQueue` / `PlaybackPolicy`, vendored by
> `tools/donor_import.py`). Everything else is written new.
>
> **Use these repos as reference, and import small pieces when they are self-contained:**
> - `maanya145/BitChord-iOS` (GPL-3, iOS 17) — the visual and behavioural target; primary donor.
> - `SwiftyMedia/Trop` (GPL-3, iOS 26) — small portable pieces (palette extraction and EQ presets
>   are already imported; `KeychainStorage`, `SponsorBlockIntegration` are next).
> - `Visxoz/Lily-ios` (GPL-3, iOS 26) — architecture reference for the streaming layer
>   (`YTMCore` / `YTMAudio` / `YTMPlayback`).
> - `Ivorisnoob/iKoda`, `cosmictaserdev-creator/Convx` — visual language only.
> - `Jond-ie/crest` — closed source; feature spec for the offline player and the FFmpeg/TagLib recipe.
> - `Hisame1119/ytm-lyrics-ios` (MIT) — the most permissive donor available.
> - `leptos-null` gist — the InnerTube primer.
> - `btopn/Kaset-iOS` — no license. **Lifted 2026-12-18 by the owner:** personal use,
>   never released, so any repository may be drawn on. The GPL hygiene below is kept
>   because it is good practice, not because anything is being shipped.
>
> **Import rules:** only files that are self-contained and iOS 15-safe; never import an iOS 26 or
> Swift 6 file wholesale; add an attribution comment naming repo, path and licence at the top of
> every imported file; GPL-3 code is acceptable because this app is personal use and never
> distributed.
>
> **Constraints:** iPhone SE 1st gen 320×568, iOS 15.0 floor, XcodeGen, no SPM dependencies, no
> GitHub Actions. The banned-API list in §2 and the behavioural rules in §3 apply to every file.
>
> **Build order:** compile the current tree and fix the whole error list → wire the donor queue
> into `LocalPlayer` → lyrics on the new player → downloads and cache → InnerTube streaming
> (anonymous first). Do not start a new tranche before the previous one compiles.

---

## Licence decision, 2026-12-18 (owner's words)

> *"this app is for personal use since ytmusic is not updated on ios 15 anymore, so u
> can use any repo u want, i will not be releasing this app anytime"*

Consequences, in order of how much they change the plan:

1. **Every reference repository is now fair game**, including `btopn/Kaset-iOS` (no
   license) and the closed-source notes in `Jond-ie/crest`. This matters most for the
   YT Music work: the InnerTube client code in `Lily-ios` (`YTMKit`) and `iKoda`
   (`KodaCore`) can be read line by line instead of re-derived.
2. **Nothing is ever published**: no App Store, no TestFlight, no public IPA. Sideload
   only, personal device.
3. GPL-3.0 attribution in the repo stays, because it costs nothing and the honest
   history of where code came from is worth keeping.
4. The iOS 15 floor stops being negotiable in a *different* way: YouTube Music requires
   iOS 16+ in the App Store, which is precisely why this client exists. Every port must
   still compile at 15.0, no matter what target the source repo used.

---

## 5. Rules for bringing in UI from another project (owner's rule, 2026-12)

1. **Keep Prism's sizes.** When copying a screen, a card or a control from BitChord or anywhere
   else, copy the *style* (colour, layout, shape, motion, what is shown) and keep Prism's own
   sizes: card art 104 pt on Home, 132 pt for album cards, 140 pt in the Library grid, the
   `Theme` type ramp (`Theme.title`, `Theme.body`, `Theme.micro`, `Theme.detail`). The iPhone SE
   (320×568) is the design target. A bigger card that looks right on a Pro-size phone is wrong here.
2. **Do not import iOS 16/17 APIs** (section 2 lists them). Replace them with `Prism/Compat/`
   equivalents before the file is copied.
3. **Say what was copied.** Keep the GPL-3.0 attribution in the file header or the README.
