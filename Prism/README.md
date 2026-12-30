# Prism

A personal offline music player for iPhone (iOS 15+), built for a 320×568 screen first.

**The app is `Prism/App/`.** It is a fresh base, not a fork of the old Prism27 UI:

| Layer | Where | What |
|---|---|---|
| Design system | `App/Design/` | Tokens and components: panels, pills, keys, stat cards, track rows |
| Shell | `App/Shell/` | Custom tab bar, now-playing dock, the player card |
| Screens | `App/Screens/` | Home, Library, Search, Settings |
| Player | `App/Player/` | Full player with pull-to-close, hairline scrubber, up-next |
| Engine | `App/Core/` | `AVAudioEngine` file player (gapless queue, 10-band EQ, seek), library scanner, formatting |
| Compat | `Compat/` | iOS 15 shims for the donor code: `Duration`, `ContinuousClock`, `withLock`, `ObservationRegistrar`, SwiftUI back-fills |
| Donor | `Donor/` | BitChord's `BitChordCore`, `PlaybackQueue`, `PlaybackPolicy` — vendored by `tools/donor_import.py`, not yet wired |
| Legacy | `Legacy/` | The previous Prism27-derived UI. **Excluded from the build**, kept for reference |

## Importing music

Copy audio into the app's Documents folder (Files app → On My iPhone → Prism) and
rescan in Settings. FLAC, ALAC, WAV, AIFF, CAF, MP3 and AAC decode natively at
their own sample rate; the library shows each file's real codec, resolution and
bitrate, and marks anything above CD as HI-RES.

DSD, APE, WavPack and TAK need FFmpeg and are deliberately not claimed yet.

## Building

```bash
brew install xcodegen
./tools/verify.sh          # build for the simulator, unsigned
./tools/verify.sh --test   # plus the host-less unit tests
```

## Third-party

- Colour extraction and equalizer presets: imported from Trop (GPL-3.0), personal use only.
- Marquee text (`App/Design/MarqueeText.swift`): adapted from Trop (GPL-3.0) for iOS 15.
- Playback queue and policy: vendored from BitChord-iOS (GPL-3.0), personal use only.
- See `docs/ytmusic-clients-survey.md` for why no other public client could be the base.
