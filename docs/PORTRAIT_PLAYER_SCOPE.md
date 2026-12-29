# BitChord portrait player: step 1 scope (option 1)

Source: `w4ylit/BitChord-iOS`, branch `ios-15-port-perception`, head `3b007b6`.
Status: analysis only. No code copied. Nothing committed.

## What option 1 means

Copy BitChord's full portrait player (`PortraitPlayer`, in `NowPlayingScreen.swift`, line 243 on) and
its view layer as a new player style, sized for the SE, and keep Prism's own playback engine
(`LocalPlayer`, `StreamCache`, `RemoteAutoplay`). BitChord's engine and controllers are not copied.

## View layer to copy (about 5,800 lines)

| File | Lines | Role |
|---|---|---|
| `NowPlayingScreen.swift` (`PortraitPlayer` and deck helpers) | 813 | Layout, drag, deck reveal |
| `PlayerArtwork.swift` | 286 | Sleeve, hero banner, artwork loader |
| `PlayerBackdrop.swift` | 228 | Mesh and blur backdrops |
| `PlayerControls.swift` | 830 | Transport, seek, volume |
| `PlayerDock.swift` | 814 | Artwork dock and layout motion |
| `PlayerLyricStrip.swift` | 385 | Lyric strip (lyrics style comes later) |
| `PlayerMeshFade.swift` | 110 | Backdrop fade |
| `PlayerParts.swift` | 401 | Top strip, deck, quality, credits |
| `NowPlayingModel.swift` | 203 | Pane, hero, canvas and lyrics-controls state |
| `NowPlayingState.swift` | 639 | Layout metrics, pane state, drag state |
| `NowPlayingStats.swift` | 248 | Nerd-stats text |
| `DockEdgeShade.swift` | 148 | Edge shading |
| `QueuePanel.swift` | 356 | Queue panel (Prism already has one; decide which to keep) |
| `CanvasArtworkPlayer.swift` + `CanvasFrameReads.swift` | 600 | Spotify canvas video (see decisions) |

## Dependencies that must be adapted, not copied

BitChord's view code reads these objects directly. In Prism they become a small adapter over
`LocalPlayer` and the Prism stores.

- **`PlayerController`** (BitChord engine facade). About 45 members are read by the view layer:
  `currentSong`, `position`, `duration`, `isPlaying`, `playWhenReady`, `currentItem`, `controlsLocked`,
  `sources`, `seek`, `previous`, `next`, `hasPrevious`, `hasNext`, `playingFrom`, `isSwappingVersion`,
  `isAutoplayEnabled`, `currentStream`, `toggleShuffle`, `togglePlayPause`, `toggleLike`,
  `toggleAutoplay`, `stats`, `sourceOnDisk`, `shuffleEnabled`, `sections`, `repeatMode`, `remove`,
  `pipelineStatus`, `notice`, `move`, `likeStatus`, `jump`, `isMuted`, `isBuffering`, `insert`,
  `engine`, `cycleRepeatMode`, `currentIndex`, `clearQueue`, `allowsExternalPlayback`, `actionAtItemEnd`,
  `playingFromSource`, `observe`, `play`, `preventsDisplaySleepDuringVideoPlayback`.
  Plan: a protocol, `PortraitPlayerHost`, with these members. A `LocalPlayer` adapter implements it.
  Members that have no Prism equivalent (`engine`, `pipelineStatus`, `actionAtItemEnd`) get a default.
- **`AppRouter`**: `nowPlaying` (the open/close/moving state machine, about 27 uses), `dockFrame`,
  `open`, `sheet`, `openPlaybackSource`. Plan: a small Prism `NowPlayingRouter` with the same states.
- **`AppModel`**: `accounts`, `currentLyrics`, `qualityCeiling`, `party`, `palettes`, `network`,
  `isInForeground`, `currentCanvas`, `canvas`. Plan: map to Prism stores. `party` (Listen Together)
  is out of scope, so it is removed from the view.
- **`AppSettings`**: about 20 flags, for example `legacyMeshGradient`, `showNerdStats`,
  `reduceDynamicBlur`, `reduceAnimation`, `fullBleedArtwork`, `equalizerEnabled`, `syncedLyrics`,
  `hideVolumeBar`, `hideSongStatus`, `animatedCanvas`, `canvasOverCellular`. Plan: Prism `DevOptions`
  or a new settings object, one flag at a time.
- **`LyricsShareController`** (3 uses). Plan: remove for step 1.
- **`NowPlayingModel` / `PlayerPaneState`**: copied with the view layer.

## Shared infrastructure that must come with it

- **`BitChordKit/Sources/BitChordCompat`** (`EnvironmentModel`, `TaskSleep`, `ViewCompat`). The view
  layer uses `Task.sleep(span:)`, `compatOnChange`, `compatOnGeometryChange`, and `CompatDetent`. Copy this
  package. It has iOS 16 guards with iOS 15 fallbacks, and it is needed for the iOS 15 target.
- **`Theming`** (`ArtworkMesh`, `ArtworkPalette`, `StatusBarContrast`). The backdrop needs the mesh.
- **`Perception`**. Prism already uses it (`WithPerceptionTracking`).
- **GPL-3.0 notices** on every copied file, as `docs/PORTING.md` requires.

## Decisions needed before step 2

1. **Spotify canvas video** (`CanvasArtworkPlayer`, about 600 lines). In or out for step 1? Out is the
   simpler choice: the artwork stays static.
2. **Queue**. BitChord's `QueuePanel` or Prism's current queue? Prism's queue has the fixes already
   made, so keeping it is the lower-risk choice.
3. **Listen Together** (`model.party`, `app.party`). Out for step 1, I recommend.
4. **Lyrics**. The lyric strip is in the view layer, but the full lyrics panel (`LyricsPanel.swift`,
   1,179 lines) is a later step with the lyrics styles.

## Risks

- The view layer has no compiler check here. Every copied file has to be parsed and compiled on device
  or in CI, and this sandbox has no Swift toolchain.
- iOS 16-only APIs found in the view layer are all behind `Task.sleep(span:)` or the compat package.
  Any other iOS 16+ API found during the copy will need a fallback.
- The player uses its own motion constants (`NowPlayingMotion`, `PlayerDockMotion`). They must be
  copied so the feel matches.

## Proposed step 2

Copy `BitChordCompat`, `Theming` (the palette and mesh files only), and `NowPlayingState.swift`
(layout metrics and pane state). Add `PortraitPlayerHost` and a Prism implementation. Build and test
the layout in isolation before the view files come in.

## Revised order (from the user)

1. Canvas video: left out.
2. Queue: next. Port `QueuePanel.swift` (356 lines) with its section model (`PlaybackQueue`: `QueueSections`,
   `QueueSource`, `QueueRow`, about 500 lines in total) and the helper views (`QueueRowView`,
   `QueueHeading`, `ClearQueueButton`, `AutoplayHeading`, `FadingEdges`, cover prefetch). The queue is
   drawn over the new style's backdrop. Prism's own queue stays for the other styles.
3. Full lyrics panel: `LyricsPanel.swift` (1,179 lines), with `LyricLineView` (706), `LyricTextLayout`
   (220), `LyricFrameClock` (198) and `LyricsPanelModel` (244), after the queue.

## Style rules (from the user, apply to every ported piece)

- Everything must look right on an iPhone SE screen (320 x 568 pt, 4.7 in).
- Title: large, but not too large. Match the other player styles, and check it fits one line on the SE.
- Artwork: the same size and placement as Full screen, with BitChord's blur as the backdrop instead of Prism's.
- Icons (transport, queue, close): the same size as the other player styles.
- BitChord's portrait metrics (`NowPlayingLayout.portraitMetrics`) already pick a compact style for
  small screens. That style is the starting point for the SE check.

## Open point for the queue

Compiling the port needs a Swift toolchain. This sandbox has none, and the Prism parser tool is not
working in this environment. The only compile check is a remote CI build, which the user has asked
not to trigger unless asked. So the queue port needs an explicit go-ahead to push and build.
