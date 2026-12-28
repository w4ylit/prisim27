# Playback engine port: plan (part 2 of the BitChord port)

Status: plan only. No engine code has been copied. Nothing here is compiled.
Source: BitChord-iOS, branch `ios-15-port-perception` (GPL-3.0, same as Prism).

## 1. What BitChord's engine is

| Module (BitChordKit) | Lines | Imports beyond system frameworks | Role |
|---|---|---|---|
| Playback | 5,996 | AudioCache, AudioDSP, PlaybackPolicy, BitChordCore, Perception | Engine, decks, transitions, system glue |
| PlaybackPolicy | 3,977 | BitChordCore, Perception | Decides what plays when, on what network |
| PlaybackQueue | 2,889 | BitChordCore, Perception | Queue model |
| AudioCache | 3,866 | BitChordCore, Perception, StreamResolution | Segment and file cache |
| AudioDSP | 3,275 | CoreAudio, MediaToolbox | Audio processing (EQ, DSP taps) |
| Automix | 5,599 | AutomixAnalyzer, OnnxRuntimeBindings | Beat and key analysis for automatic transitions (ML model) |
| BitChordCore | 4,321 | Perception | Shared models |
| Perception (package) | external | — | Observation backport for iOS 15 |

Inside `Playback`: `Engine` 3,221 lines (14 files, `AudioPlayerEngine` 622, `PlaybackDeck` 795),
`Transitions` 983 (`CrossfadeController`, `TransitionSpec`, `TransitionFilterRide`),
`Audio` 945 (`AudioTap`, `SkipSilence`, `PlaybackAudioProcessor`, `PlaybackStats`, `AudioContent`),
`System` 634 (`NowPlaying`, `RemoteCommands`, `AudioSessionEvents`).

App side (BitChord `App/BitChord/Services`): `PlayerController` 1,272, `PlaybackSourceFactory`
1,361, `SegmentedAudioSource` 635, `AutomixTransitions` 224, `DSPProcessor` 200, `PlaybackObservers` 498.

## 2. What Prism has now

`Prism/App/Core/LocalPlayer.swift` (1,369 lines): one `AVAudioEngine` with an `AVAudioPlayerNode`,
a 10-band EQ, and an `AVAudioPlayer` fallback. No gapless join, no crossfade, no segmented
streams, no automix. Remote items come through `StreamingPlayback.swift`.

## 3. Modules not to port

- **Automix (5,599 lines plus an ONNX runtime).** Heavy on CPU and memory for an iPhone SE (2016,
  2 GB RAM, iOS 15). Prism would need an ONNX dependency. Not recommended for this device.
- **StreamResolution (4,396 lines, JavaScriptCore and WebKit).** It decodes stream ciphers in JS.
  Prism's rule (`YouTubeAudio`) skips `signatureCipher` formats and requests no PO token, and that
  rule holds until the owner says otherwise. Porting this module would reintroduce the cipher path.
- **Canvas, ListenTogether, Downloads, InnerTube, Lyrics, Sources, Integrations, NetworkLibrary,
  Theming.** Not part of playback. Prism has its own versions or does not need them.

## 4. Slices, in order

Each slice ships alone, builds on its own, and is tested on the SE before the next starts.

**S0. Seams (no behaviour change).** Add Prism-native types that mirror BitChord's seams: a
`PlayableItem` value, and a `TransitionSpec`. `LocalPlayer` keeps playing as it does. Test: the
app behaves exactly as before.

**S1. Crossfade (Transitions).** Port `CrossfadeController`, `TransitionSpec` and
`TransitionFilterRide`, with a second `AVAudioPlayerNode` for the incoming track and volume ramps
on both. This is the smallest slice that is audible. Check the Transitions imports before
starting (the grep above did not list them per file).

**S2. Gapless join (Engine).** Port `PlaybackDeck` and `AudioPlayerEngine`. These need `AudioCache`
for the next track to be ready before the current one ends. This is the largest slice that does
not need Automix. Depends on S1 and on the `Perception` decision (section 5).

**S3. Audio processing (Audio).** `SkipSilence` and `PlaybackAudioProcessor`, then `AudioDSP` if
the EQ needs replacing. Prism's 10-band EQ stays until then.

**S4. System integration (System).** Compare with Prism's lock-screen and Control Centre code
first. Only replace it if it is missing something.

**Not planned:** Automix, StreamResolution.

## 5. Decisions needed from the owner

1. **Perception.** BitChord uses the Perception package for observation on iOS 15. Options: add the
   package as a dependency (SwiftPM, MIT), or use the `compat*` helpers the port already has.
   Recommendation: add the package once, before S2.
2. **AudioCache disk use.** Gapless needs cached segments. How much disk may the cache use on the
   SE, and should it clear on sign-out?
3. **Automix.** Confirm it stays out. Otherwise it needs its own device-capability plan.
4. **StreamResolution.** Confirm it stays out, given the `YouTubeAudio` rule.

## 6. Risks

- No compiler in the sandbox. Each slice must be built on the owner's machine before it is merged.
- iOS 15 only. BitChord has known iOS 16 and 17 calls (`LyricLineView.swift`, `LyricsPanel.swift`);
  each one needs a `compat*` replacement.
- The SE (2016) has 2 GB RAM and a dual-core A9 chip. Test with the 200+ song library on the device.
- GPL-3.0. Keep the BitChord notices in every copied file.
