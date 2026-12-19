# Crest's engine and UI library — what they did, what we do

Second pass over the IPA, this time at the level of classes, selectors, property
encodings and symbols rather than licence text. 52 Objective-C classes in the
core, 20,515 Swift symbols in `libCrestUI.dylib`, 627 named types.

## The engine

| | Crest | Prism today |
|---|---|---|
| Decode | FFmpeg + own decoders → **`AVAudioSourceNode`** render block | `AVAudioFile` → `AVAudioPlayerNode` |
| Who owns the clock | the render callback | `AVAudioPlayerNode` |
| Gapless | any format, any sample rate, continuous pull | only when consecutive files share a rate |
| Crossfade / Automix | inside the callback, two streams + Signalsmith stretch | none |
| DSP | EQ → timePitch → reverb → limiter, all bypassable | 10-band EQ |
| Latency | `setPreferredIOBufferDuration:` | default |
| Reports | `bitPerfect`, `bitPerfectBlockers`, `signalPath`, `quality`, `hiRes`, `bitDepth` | **added this tranche** |

`AVAudioSourceNode` is the whole difference. `AVAudioPlayerNode` schedules
*files* and the node decides when to play them; a source node is asked for
frames and the app decides what those frames contain. Crossfading two tracks,
stretching one of them to match tempo, and staying gapless across a 44.1 → 48 kHz
boundary are all just branches in a render callback. On `AVAudioPlayerNode` each
of those is a fight.

They also expose the *reason* a file is not bit-perfect, in plain sentences:

```
lossy file (decoded, not bit-perfect)
this output runs at 48 kHz, not 44.1 kHz (resampled)
DSD file: iOS only plays PCM, so it's converted
24-bit file: wider than the 24 bits a float carries exactly
```

That last one is the honest kind of detail most players leave out.

**Adopted now:** `SignalPath` with exactly this vocabulary, a Settings panel that
lists the blockers, ReplayGain applied as an EQ global stage (album gain when a
whole album is queued, track gain otherwise), and **fade on pause** — 70 ms ramp
instead of a cut, so a pause never clicks.

**Next, and it is the big one:** move to `AVAudioSourceNode` + a ring buffer fed
by a decode thread. Until that exists, crossfade, Automix and true gapless are
each a special case; after it, they are one callback with two read heads.

## The state layer

`CRPlayerModel`, `DeckModel`, `LyricsModel`, `UpNextModel`, `Look`,
`SettingsModel`, `TrackListModel`, `SearchModel` — `@Published` singletons
(`.shared`), read by views and written only through explicit setters
(`setReplayGain`, `setCrossfade`, `setLyricsOnline`, `togglePitch`, `saveEQ`).
The setter persists and notifies. Views stay dumb. Prism does this already with
`LocalPlayer`; the difference is Crest has *twelve* of them, one per screen, so
no screen owns logic.

`Look` deserves a mention: `shelves`, `normalisedShelves`, `hiddenShelves`,
`defaultTools`, `maxTools`, `toolRow`, `miniLine`, `miniNext`, `minorSwipe`,
`lyricsCard`, `lyricsCentred`, `lyricsSize`, `albumFullBleed`, `coverAccent`,
`statsNumbers`, `statsPeriod`. Layout is a persisted data model, not a branch in
a view body. That is what makes its skins possible.

## The UI library

627 types, of which the pages are `HomeModel/SearchView/NowPlayingScreen/
QueueView/LibraryHubView/PlaylistsView/TrackListView/AlbumsGrid/ArtistsView/
GenresView/FolderView/BooksView/LyricsView/EQView/SettingsView/SkinsPage/
CustomizePage/HistoryView/ScrobbleLogView/TransferModel`. The components:
`ValueRow`, `FormRow`, `FormSection`, `MenuChip`, `DeckChip`, `FaderRow`,
`PresetRow`, `ListRow`, `Knob`/`AnodisedKnob`/`KnobTouch`/`TouchTracker`,
`AcrylicPlate`, `GPUGradient`, `MarqueeLabel`, `Spectrum`, `EQCurveView`,
`GradientFade`, `GlassRim`, `AmbientView`, `WaveformScrubber`, `MiniPlayer`.

Two structural decisions we should steal outright:

1. **UIKit owns the player's presentation.** `CRPlayerPresentation` +
   `CRPlayerTransition` implement `UIViewControllerAnimatedTransitioning` and
   `UIViewControllerInteractiveTransitioning`, with `UIViewPropertyAnimator`,
   `UISpringTimingParameters` and `CASpringAnimation`. The player arrives as a
   transition between two containers that both stay alive; there is no window
   where a gesture is live inside a view being destroyed. Every SwiftUI crash
   hypothesis we chased lives in that gap — Crest never enters it.
2. **Metal for the visuals, not SwiftUI gradients.** Embedded MSL:
   `cra_vertex/cra_fragment` (ambient) and `crv_vertex/crv_feedback/crv_present`
   (spectrum with a feedback texture and a soft roll-off,
   `1.0 - exp(-c * 1.35)` instead of a hard white). Uniforms are
   `c0, c1, c2, time, bass, mid, treble` — the artwork palette *and* the spectrum
   feed the same shader. It degrades gracefully too: "The visualizer needs Metal,
   which isn't available here."

Also present: `CRCarPlaySceneDelegate` (CarPlay), a Watch bridge, a widget bridge,
and `CRTransferServer` — a local HTTP server so a browser can upload music
straight into the library. That last one is the answer to "how do I get 10 GB of
FLAC onto an SE without iTunes".

## The store

SQLite, WAL mode, and a schema that is mostly analytics:

```sql
tracks(path PK, stamp, missing, rating, playCount, …)
plays(path, at REAL, seconds REAL, counted)         -- hour-of-day, per-day totals
pins(position, kind, key)                            -- pinned shelves
playlists(id, name, rules, created)                  -- smart, by rules
analysis(path PK, duration, start, end, outro, loudness, peak, waveform, …)
palettes(albumKey PK, palette)                       -- artwork colours, cached
scrobble_queue(service, state, at, nextTry, …)       -- offline scrobbles, retried
```

Every one of those is a feature we have as a pile of JSON in memory: listening
statistics, smart playlists, artwork palettes cached per album, analysis cached
per track, scrobbles queued when offline.

## Order of work, honestly

1. ~~Signal path, ReplayGain, fade on pause~~ — done.
2. `AVAudioSourceNode` + ring buffer + decode thread. Everything above the line
   in the table waits for this.
3. A real store (SQLite) — `tracks`, `plays`, `analysis`, `palettes`. The scan
   becomes a cache, not the library.
4. Transfer server for imports. Cheap, and it removes the worst part of owning
   an iPhone SE as a music player.
5. Metal visuals last. Lovely, and worthless until the rest is solid.
