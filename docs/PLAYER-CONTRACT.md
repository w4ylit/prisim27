# Player contract — two agents, two branches

> **Suspended 2026-12-15**, at the owner's word: z.ai has not landed any work and
> is already at its usage limits. The freeze on `Prism/App/Player/**` is **lifted**;
> this branch owns the player again and works on it directly.
>
> What stays valuable here: everything below the ownership table — the published
> API of `LocalPlayer`, the iOS 15 rules, the 320 pt rules, the hand-off checklist.
> That is a description of the engine's surface, and it is worth keeping accurate
> whether or not a second agent ever exists.
>
> What is retired: the folder split and the idea that two players can race. If
> z.ai does land something later, the reconciliation is **take one wholesale** —
> theirs or ours — not a merge of two `NowPlayingView`s. The seam that makes that
> cheap is that the engine talks to no view.

Agreed 2026-12-18: **z.ai builds a separate player UI (with lyrics) on its own
branch.** This branch owns the engine, the library, streaming, the shell, the
design system and CI. The two must meet without a merge war, so the seam is
written down here and treated as an API.

## Where the code lives

| Path | Owner | Rule |
|---|---|---|
| `Prism/App/PlayerUI/**` | z.ai | New folder, whole player UI. Nothing else may live here |
| `Prism/App/Player/**` | this branch | The current player (`NowPlayingView`, `LyricsScreen`, `QueueScreen`). Frozen while z.ai works — no edits from either side, **except at the owner's direction**: 2026-12-15, the owner asked for swipe-down to share the tap's animation and for the player to open while a remote stream resolves. Both are in `NowPlayingView` + engine state (`isPreparing`). If z.ai has started from an older `NowPlayingView`, take `isPreparing` and the `PullDownHandle` block as the required deltas |
| `Prism/App/Core/**` | this branch | Engine, library, state. **Read-only for the UI** |
| `Prism/App/Design/**` | this branch | Tokens and components. Propose changes, do not fork them |
| `Prism/App/Screens/**`, `Shell/**` | this branch | |
| `Prism/App/Streaming/**` | this branch | |

Putting the new UI in its own folder makes the hand-off a single line instead of a
conflict resolution: `RootShell` renders `NowPlayingView()` today, and would render
`PlayerUI.Host()` if that is the one that wins. Two players cannot both be mounted.

## What the UI may rely on (this is the API)

`LocalPlayer` (`@EnvironmentObject`), read-only published state:

```
current: Track?          isPlaying: Bool        currentTime: TimeInterval
duration: TimeInterval   queue: [Track]         queueIndex: Int
palette: [Color]         lyrics: LyricsDocument? lastError: String?
sleepEndsAt: Date?       sleepAtEndOfTrack: Bool
upNext: [Track]          progress: Double       focusLineIndex: Int?
sleepTimerActive: Bool   sleepRemainingMinutes: Int?
```

New since the freeze lifted: `isPreparing: Bool`, `prepare(_:)`, `abortPreparation(_:)`,
`enqueue(_:)`, and `resolvePending` — the seam that lets the queue hold names whose
audio does not exist yet (`LocalPlayer.isPending(_:)`).

Commands: `play(_:in:)`, `playAll(_:shuffled:)`, `togglePlayPause()`, `resume()`,
`pause()`, `next()`, `previous()`, `seek(to:)`, `jump(to:)`, `playNext(_:)`,
`removeFromQueue(at:)`, `clearUpNext()`, `setSleep(minutes:)`,
`setSleepEndOfTrack()`, `clearSleepTimer()`.

Settable: `shuffle`, `repeatMode`, `equalizerPresetID`.

Frozen for the duration of z.ai's work. If a UI genuinely needs something else,
it is added to `LocalPlayer` **here** first, then used there — never by reaching
into `queue`/`audioFile`/the engine.

## Rules the UI must respect

- **iOS 15 APIs only.** No `NavigationStack`, no `.searchable`, no
  `presentationDetents`, no `scrollIndicatorInsets`, no `.toolbarBackground`.
- **320 pt wide.** The SE is the reference device, not a simulator default.
- **Hairline scrubber, small thumb** — a big Slider thumb is a hard no.
- **Everything pushes inside tabs**; sheets only for pickers. The player itself is
  the exception: it covers the shell and is pulled down to close.
- **No navigation hijack**: starting playback never navigates.
- `Theme.*` for every colour, font and metric. No literal hex or point sizes.
- Lyrics are **line-timed**. Never word-level, never a synthetic sweep.
- `Track.artwork` is cached and already shrunk — call it freely, do not decode
  `artworkData` yourself.

## Hand-off checklist (either direction)

1. The engine builds green on this branch **before** the UI branch rebases.
2. The UI branch contains only `App/PlayerUI/**` plus, if unavoidable, an import
   line in `RootShell`.
3. `tools/audit_api.py` passes — it catches the one thing neither agent can see
   without a compiler: a member that does not exist.
4. No duplicate top-level type names across `App/`, `Donor/` and `Legacy/`.
5. Whoever swaps the player posts the build log for the merged tree.
