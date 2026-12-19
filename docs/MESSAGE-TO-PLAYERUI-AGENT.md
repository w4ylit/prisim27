# Message for the player-UI agent

Context you need before touching anything.

---

## What happened

You were asked to build **a separate player UI — its own app — that is
compatible with Prism**, so you could own the interface and the lyrics while
this branch owns the engine. Instead the work landed as edits across the whole
app: core, screens, shell, project files.

I understand why. A UI needs something to render, and the fastest way to get a
picture on screen is to take the app that already has state in it. But it has
left us with two implementations of the same app that cannot be merged: your
version has its own player, its own state, and its own assumptions, while this
branch has spent the same period fixing the engine (Opus decoding, m4a
diagnosis, playback stability), the library scanner and the shell. Neither can
be dropped, and mixing them is how a working app stops working.

The scope was not a suggestion. `docs/PLAYER-CONTRACT.md` has been in the repo
since 2026-12-18 and says exactly where your code lives. This message is that
contract restated in plain terms, plus what to do with the work you have already
done — because it is good work and I want it shipped, just not at the cost of
the app around it.

---

## The arrangement, precisely

**You own one folder:** `Prism/App/PlayerUI/**`.

Everything else in `Prism/` is read-only to you. That includes `App/Core/`
(the engine and `LocalPlayer`), `App/Screens/`, `App/Shell/`, `App/Streaming/`,
`App/Design/`, `App/Lyrics/`, `Compat/`, `project.yml`, and every test target.

`App/Player/` — the current player — is **frozen**. Do not edit it, do not
delete it, do not "improve" it in place. It has to keep working for users while
your replacement is built, and it is the reference for behaviour we have already
agreed on.

Two players cannot both be mounted. When yours is ready, the switch is one line
in `RootShell`:

```swift
// today
NowPlayingView()
// when yours wins
PlayerUI.Host()
```

That is the entire integration. If your work cannot be delivered as that one
line, it is not finished.

### What "separate app" means concretely

Your UI must be able to run **on its own**, against the player API, without any
part of Prism changing:

- A single entry point: `PlayerUI.Host()`. It takes `LocalPlayer` from the
  environment and nothing else.
- No references to anything outside `PlayerUI/` except `LocalPlayer`,
  `Track`, `LyricsDocument`, `LyricLine`, `Theme`, and the design components in
  `App/Design/`.
- If you want to run it standalone for development, make yourself a scratch
  target *in your branch* that constructs a `LocalPlayer` and a small fake
  queue. Do not add that target to `project.yml` on `main`, and do not add
  fixtures to the real library.

---

## The API you may use

`LocalPlayer`, as `@EnvironmentObject`. Read-only:

```
current: Track?            isPlaying: Bool          currentTime: TimeInterval
duration: TimeInterval     progress: Double          queue: [Track]
queueIndex: Int            upNext: [Track]           palette: [Color]
lyrics: LyricsDocument?    focusLineIndex: Int?      lastError: String?
sleepEndsAt: Date?         sleepAtEndOfTrack: Bool   sleepTimerActive: Bool
sleepRemainingMinutes: Int?
```

Commands:

```
play(_:in:)  playAll(_:shuffled:)  playNext(_:)  togglePlayPause()  resume()
pause()      next()                previous()    seek(to:)          jump(to:)
removeFromQueue(at:)  clearUpNext()
setSleep(minutes:)  setSleepEndOfTrack()  clearSleepTimer()
```

Settable: `shuffle`, `repeatMode`, `equalizerPresetID`, `bitPerfectMode`,
`fadeOnPause`, `replayGainEnabled`, `onlineLyricsEnabled`.

That is the whole surface. Nothing in your UI may touch `queue`, `audioFile`,
the engine, the session, or the library scanner. If you need something that is
not here, **write it down** in `docs/PLAYERUI-REQUESTS.md` — one line, what you
need and why — and this branch adds it to `LocalPlayer` first. Then you use it.
That ordering is not bureaucracy: reaching into engine internals from a view is
how the last three playback bugs happened.

---

## Rules the UI must respect

These are not style preferences. Each one is a bug we have already paid for.

1. **iOS 15 APIs only.** No `NavigationStack`, `.searchable`,
   `presentationDetents`, `.toolbarBackground`, `scrollIndicatorInsets`.
2. **320 × 568 is the reference screen**, not a simulator default. A fixed-size
   cover does not fit: the last build pushed its bottom row off the screen. Derive
   sizes from the measured height.
3. **Hairline scrubber, small thumb.** A big `Slider` thumb is a hard no.
4. **Line-timed lyrics only.** Never word-level, never a synthetic sweep. If a
   source gives unsynced text, it is not usable as timed lyrics.
5. **Everything pushes inside tabs.** Sheets only for pickers. The player is the
   exception: it covers the shell and is pulled down to close.
6. **Never put a `DragGesture` on the player card.** We lost three builds to the
   dismissal crash and it was not what we thought: the reports were `0x8badf00d`
   watchdog kills — the app hanging, not faulting. A SwiftUI gesture on a
   full-screen view, torn down while it is live, is one way to get there. Do the
   dismissal with a `UIPanGestureRecognizer` in a `UIViewRepresentable` (see
   `App/Player/PullDownHandle.swift` for the pattern) and **one** tap recogniser
   in the same view. A SwiftUI tap layer over a UIKit gesture silently eats the
   drag — that was the last bug.
7. **The player stays mounted.** Do not add conditional unmounting of the
   container. But do not rebuild it while it is off-screen either: that costs a
   full view-tree rebuild five times a second and it showed up as CPU.
8. **`Theme.*` for every colour, font and metric.** No literal hex, no magic
   point sizes. If a token is missing, request it — do not fork the palette.
9. **`Track.artwork` is already cached and shrunk.** Call it freely; never
   decode `artworkData` yourself in a view body.
10. **No new dependencies.** No packages, no frameworks, no DSP. The build is
    already carrying a vendored Opus decoder and every file costs build time.

---

## What to do with the work you already have

Do not start over, and do not throw it away. Convert it:

1. **Move, do not re-implement.** Every view, style and lyric component you wrote
   goes into `Prism/App/PlayerUI/`, keeping its structure.
2. **Delete your edits everywhere else.** If you changed `Screens/`, `Shell/`,
   `Core/` or `project.yml`, revert those files to upstream. Your branch should
   show changes **only** inside `PlayerUI/` (plus, if you need it, your own
   scratch target).
3. **Cut the seams.** Where your player calls into state it invented, call
   `LocalPlayer` instead — the state in the list above already covers everything
   a player needs. Where you need something missing, log it in
   `docs/PLAYERUI-REQUESTS.md`.
4. **Delete any duplicate engine.** If you wrote your own playback, artwork
   loading, library scanning or network fetches, delete it and bind to the
   contract. Two engines is the failure mode we are trying to avoid.
5. **Expose `PlayerUI.Host()`** with no arguments.

Then verify, in this order:

- [ ] `grep -rn "import " Prism/App/PlayerUI/` shows nothing outside
      SwiftUI/UIKit/AVFoundation/Combine
- [ ] no file under `PlayerUI/` mentions `audioFile`, `engine`, `AVAudioSession`
- [ ] `git diff --stat main...HEAD` touches only `PlayerUI/**` (and your scratch
      target, if you added one)
- [ ] `PlayerUI.Host()` renders on a 320 × 568 simulator with the player closed,
      open, on the lyrics screen, and with an empty queue
- [ ] pull-down closes it, tap on the handle closes it, and neither leaves the
      app hung
- [ ] lyrics scroll follows the current line, and manual scrolling pauses the
      follow without losing the position

---

## Why I am being strict about this

The app is one person's music player on an iPhone SE running iOS 15. It has just
started working: local FLAC and ALAC play, metadata is read, seeking works,
Opus files now decode, and the hang that killed three builds is gone. That state
is fragile, and it was expensive.

Your part — the player screen and the lyrics — is the part that should make it
beautiful. That job is easier, not harder, with a stable engine underneath and a
frozen surface on top. The contract exists so your work can be dropped in
without touching anything else, and so it can be removed again if it loses.

Build inside the box. It is a big box.
