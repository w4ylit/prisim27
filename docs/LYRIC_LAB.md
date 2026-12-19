# Lyric Lab — the LRC workbench branch (`zai/lyric-lab`)

A self-contained lab inside the Prism app for two jobs that belong together:
exercising a full player UI **and** authoring line-timed LRC lyrics. It is
reached from Settings → "Lyric Lab" and owns nothing in the shipping player
path — `App/Player/**` stays frozen per the contract.

## Files

```
Prism/App/LyricLab/
  LabPlayer.swift         LabPlayer (silent transport) · LabFixtures · labFocusLineIndex
  LyricLabDocument.swift   EditableLine · the editable document (import/export, stamps)
  LabLyricsView.swift      the synced display · LabBackground · LabLyricsPanel
  LabStampEditor.swift     tap-to-stamp editor · LrcFilePicker · LabShareSheet
  LabPlayerScreen.swift   BitChord-style player screen · LabQueueScreen
  LyricLabHome.swift       the lab root (stats, links, notes)
Prism/App/Screens/SettingsScreen.swift   one NavigationLink under a "Lab" section
```

New files land in `Prism/App/` so XcodeGen picks them up (`sources: - App` in
`Prism/project.yml`); the Settings entry is the only touch on another agent's
file.

## The transport

`LabPlayer` mirrors `LocalPlayer`'s published surface (`current`, `isPlaying`,
`currentTime`, `duration`, `queue`, `queueIndex`, `shuffle`, `repeatMode`)
on a silent 0.2 s `Timer` clock — the same tick the engine uses — plus a rate
dial (1× / ½× / ¼×) so hand-stamps can be placed at quarter speed. No audio
engine runs: the point is player UI and lyric timing on a real device without
wiring audio. Retargeting the lab UI to the real player is mechanical member
renaming; nothing structural changes.

`LabFixtures` are synthetic and labelled honestly — the queue screen says so
on the device.

## The document

`LyricLabDocument` wraps the app's own `LyricParser`: imports go through
`parseLRC` / `plainLines`, `[ti:]`/`[ar:]` headers are honoured, and the export
(`lrcText`) is verified by reading it back with the same parser
(`roundTripCount` vs `stampedCount` — the home screen shows it). Anything the
lab exports therefore loads in the shipping player unchanged.

Display shape is stored, not computed: `displayLines` / `displayRows` are
index-aligned (timed sorted by stamp, untimed after) and rebuilt on mutation
only, so a five-times-a-second transport tick cannot churn `ForEach` identity.
`load(_:)` replaces content in place because several pushed views observe one
document object.

Untimed lines never highlight and never seek — `labFocusLineIndex` returns
nil for an unsynced document, the same rule as the real player's
`focusLineIndex`.

## The surfaces

- **Player** — BitChord's layout: artwork high and centred, hairline scrubber
  with a 9 pt thumb, play key flanked by shuffle/repeat, four small keys below
  (lyrics, queue, rate, editor). Pushes, no sheets.
- **Lyrics** — the mandated behaviour: follow driven by the focus index only,
  manual scroll holds four seconds with a RESUME chip, taps on timed lines
  seek. No frame clock, no measured viewport.
- **Stamp editor** — transport strip, the STAMP key (playhead → cursor line,
  advances), text field per line, long-press for nudges (±0.1 s), re-stamps
  and deletes, Fill Even between two anchors, import/paste, copy, share as a
  real `.lrc` file.

## Discipline

iOS 15 floor and the BRIEF §2 banned list, checked line by line against the
lab tree: no `NavigationStack`, no `@Observable`, no two-parameter `onChange`,
no `ShareLink` (`UIActivityViewController` representable instead), no
`presentationDetents`, no `.smooth`; `.timingCurve`/`.spring` for animation.
320 pt first: horizontal paddings 16–20, artwork 208 pt, the transport keys
fit five across on a 320 pt row, no fixed widths over ~60 pt in a flexible
row.

## Building the SE test IPA

`codemagic.yaml` → workflow `prism-ipa` triggers on push to **any** branch
(`pattern: '*'`), so every commit on `zai/lyric-lab` builds: XcodeGen →
`xcodebuild` (Release, iphoneos, unsigned) → `Prism.ipa` artifact. On the
free plan (500 macOS min/month, artifacts 30 days) pick the newest build for
this branch on the Codemagic dashboard and download `Prism.ipa`. The IPA is
unsigned: sideload it (AltStore/Sideloadly/idevicesigner) to an iPhone SE 1st
gen — the deployment target is 15.0 and the layout is designed for 320×568.

Tests are advisory in that workflow; the IPA is produced by the app target
compiling.

## Fold-in

The lab respects the two-player rule — nothing is mounted in `RootShell`.
Integration of whichever surfaces win is per `docs/PLAYER-CONTRACT.md`: the lab
screen is one `NavigationLink` in Settings today; moving a surface into the
shipping player is a view swap plus member renames, not a refactor.
