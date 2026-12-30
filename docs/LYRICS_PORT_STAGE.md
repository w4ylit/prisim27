# BitChord lyrics port: stage note

Status: in the app build from build 417 (`Prism/App/Lyrics/BitChord/`). Not compiled here (no Swift toolchain). The BitChord style is chosen in the lyrics pen and shows `BitChordLyricsHost` in the full-screen player; the other styles are unchanged. The lyrics port is not wired into
the app. The `.bitchord` lyric row still uses Prism's own panel.

Option 2 (chosen): keep BitChord's panel layout and replace only the player, session, and settings inputs with
Prism's. Translation, sharing, and pick mode are not in this port.

## Files

Staged, outside the build (`Donor` is not in `project.yml` sources):
- `BitChordLyricAdapter.swift`: `BCLyricWord`, `BCLyricAlignment`, `BCLyricLine`
  (with a computed `background` from the first backing string), `BCLyricType` (bold), `BitChordLyricAdapter`.

- `LyricFrameClock.swift`: BitChord copy. BitChord imports removed; `TrackLog` becomes `Trace.mark`; the display-link
  target is `@MainActor` and has no `assumeIsolated`.
- `LyricTextLayout.swift`: BitChord copy. All lyric weights are bold (BitChord had heavy and semibold).
- `LyricLineView.swift`, `LyricsPanelModel.swift`, `LyricsPanelChrome.swift`, `LyricPlayback.swift`, `GrowingWord.swift`,
  `LyricsText.swift`: BitChord copies, renamed (`LyricLine` to `BCLyricLine`, `LyricWord` to `BCLyricWord`,
  `LyricAlignment` to `BCLyricAlignment`). `LyricsText` logs under subsystem `app.prism`.
- `LyricsPanel.swift`: root `LyricsPanel(lines:trackKey:clock:isPlaying:onSeek:)`. Content `LyricsPanelContent` owns
  the model. The session, translation, share, and pick code is removed; the translation discs are removed. The list
  is passed inert translation and pick values. `L10n` strings are literals. The track key reaches the list, so the
  scroll re-places on a new song. Tracking is replaced by `letterSpacing` (iOS 15).
- `LyricSweep.swift`: the sweep members of BitChord's `LyricLine`, on `BCLyricLine`. Computed per call (BitChord
  caches them). `timingSource` is not in the port's model, so its branch is left out.
- `LyricMath.swift`: `lyricCubicBezier`, copied from BitChord's `ThemingMotion` (BitChord's `Theming` module is not used).
- `LyricsCompat.swift`: the iOS 15 forms of the BitChord compat calls the panel makes, plus `lyricIsSectionHeader`
  (BitChord's `GeniusProvider.isSectionHeader`).
- `BCLyricsSettings.swift`: the three flags the panel reads (`lyricsBlur`, `reduceDynamicBlur`, `reduceAnimation`).
  Prism has no toggle for these, so they are fixed: blur by distance is part of BitChord's look, and Reduce Motion
  comes from the system.
- `BitChordLyricsHost.swift`: takes `document`, `trackKey`, `player` (`LocalPlayer`), `onSeek`. Sets `clock.source`
  from `LocalPlayer.currentTime` and `isPlaying`. Reports on each `PlaybackClock.shared.$tick` through `onReceive`,
  so the host's body does not redraw at 20 Hz. A new `trackKey` resets the clock. A change in line count refreshes
  the lines.

## Decisions

- Lyric weights: bold, not semibold, for BitChord's text (user).
- Animation: copied from BitChord (line motion, ad-libs, instrumental dots).
- Sizes: one factor, `lyricPointScale` = Prism `LyricsSize.points` × `DevOptions.lyricScale` ÷ 30 (BitChord's plain size).
  Every BitChord typeface is multiplied by it in `ScaledLyricVoice`, so the hierarchy keeps its proportions. At standard
  (23 pt) the plain line is 23 pt (BitChord's is 30) and the lead is about 26 pt (BitChord's is 34).
- Prism has no lyric blur or reduce-motion toggle; see `BCLyricsSettings`.

## Still to do

1. Done in build 417: files moved to `Prism/App/Lyrics/BitChord/` (`App` is already in `project.yml` sources, so no project change); `NowPlayingView` shows `BitChordLyricsHost` for the `.bitchord` style. Still open: `LyricsPanelView`'s approximate `bitchordRow` (and `BitChordLyricMotion`) is now unreachable from the player; remove it in a cleanup pass.
2. Check the layout at 320 pt (SE width).
3. Performance: `LyricSweep` computes per call, and `isLifted` runs for every row each frame. Profile on device.
4. `LyricLineView` still has a translation-particle view (`LyricsTranslationMotion` comment) that is unused. Remove it
   in the cleanup pass.
5. `LyricSweep` name is clear, but Prism's `LyricsPanelView.swift` has a private `LyricSweep` view. Rename one before the move.
6. Remove the inert translation and pick parameters from `LyricsList` (kept to keep the layout unchanged).

## Loss note

The first set of staged files lived under `/tmp`, which is not part of the workspace snapshot, and was lost. This tree
was rebuilt from BitChord `3b007b6` by `/tmp/rebuild_lyrics.py` plus the additions above. Keep staged work inside the
workspace root.
