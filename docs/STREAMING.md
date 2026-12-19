# Streaming: YouTube Music on an iOS 15 device

The reason this app exists: YouTube Music needs iOS 16, the owner's SE runs 15.

## What is built (this tranche)

`Prism/App/Streaming/InnerTube.swift` — anonymous **WEB_REMIX search**.

- `POST https://music.youtube.com/youtubei/v1/search?key=<public web key>`
- Context: `clientName: WEB_REMIX`, `hl`, `gl`. No auth, no cookies, no account.
- `params` for songs only: `EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D`.
- Response is walked **recursively** for `musicResponsiveListItemRenderer`, because
  the nesting differs per endpoint and changes without notice. Fixed paths break.
- Each item yields: `videoId` (from `playlistItemData`, else the title's
  `watchEndpoint`), title, artist, album, duration, largest thumbnail.
- `Prism/Tests/InnerTubeTests.swift` pins the parse against a fixture shaped like a
  real answer, including an item with no thumbnail and no album.

**Up next is now YouTube Music's, not ours.** `InnerTube.nextUp(videoID:)` posts to
`youtubei/v1/next` with the radio id the web client builds (`RDAMVM<videoId>`), and
parses `playlistPanelVideoRenderer` by the same recursive walk — including the
wrapper renderer that holds the primary one, `simpleText` titles, and bylines split
into runs. `Prism/Tests/InnerTubeTests.swift` pins all of it against a fixture that
is **valid JSON, checked**, not just brace-balanced.

`RemoteAutoplay` is the joint: InnerTube names the queue, `StreamCache` turns each
name into a file the engine already plays. One track is resolved ahead of playback,
during the current track, so a boundary does not wait on a download.

Not built yet: browse, library, playlists, account.

## The fallback: YouTube Music's own audio

JioSaavn serves most of the catalogue but not all of it — regional releases, new
singles, covers, uploads. When matching fails, `YouTubeAudio` asks
`youtubei/v1/player` directly. Implemented in `Prism/App/Streaming/YouTubeAudio.swift`.

Two limits are **deliberate**, not unfinished:

- Formats offered only as `signatureCipher` are skipped. Deciphering that is a
  JavaScript engine and a permanent maintenance tax; a client that returns a plain
  `url` is cheaper. Three clients are tried in order (`ANDROID_VR`, `IOS`,
  `WEB_REMIX`) because what one refuses another may hand over.
- No PO token, so the CDN may throttle the bitrate. Reduced but correct audio beats
  silence for a song nothing else serves. This is the ceiling of the route without
  the `SwiftyTube` vendoring described below.
- Only `audio/mp4` is accepted, because the engine opens MP4 natively. A WebM
  container would need another demuxer; skipping it is more honest than pretending.

## Playback is the hard part, and it is the next decision

Three routes, all seen in the reference clients:

| Route | Notes | Offline? |
|---|---|---|
| Direct stream URL | `youtubei/v1/player` → `streamingData.adaptiveFormats`. URLs are **throttled to ~64 kbps** unless the request carries a valid **PO token** and the signature is deciphered (`n`/`sig` transform). This is what `yt-dlp` and Trop do, and it needs a signature solver | yes, with a downloader |
| Web player in `WKWebView` | Kaset's approach: DRM is handled by the browser, the audio element plays Premium content. Simple, but no offline cache and no EQ chain | no |
| Captured media segment download | Resolve with a PO token, fetch `googlevideo` URLs, store the m4a/opus. Offline, but the token dance must be maintained | yes |

Port sources, now that the licence decision allows reading any repo:
`Lily-ios/YTMKit` (`YTMCore`/`YTMAudio`/`YTMPlayback`), `iKoda/KodaCore`,
`SwiftyMedia/Trop` (`PlayerService`, downloads, SponsorBlock), and the InnerTube
reverse-engineering gist recorded in `docs/ytmusic-clients-survey.md`.

## The vendoring plan (sized, not started)

`SwiftyMedia/SwiftyTube` (GPL-3, 249 files / 24.7k lines) is what Trop actually uses
for resolution: cipher executor, PO token generator (JavaScriptCore via `SwiftyJS`),
format selector, client fallback chain, SABR. Everything the hard route needs already
exists there.

It declares `.iOS(.v17)`, but the only iOS 16+ constructs it relies on are
`Duration`, `ContinuousClock`, `Task.sleep(for:)` and `OSAllocatedUnfairLock` —
**17 + 9 + 15 ≈ 41 sites**. `Shared/Cipher` (813 lines) and `Shared/PoToken`
(641 lines) have **zero** of them; `Shared/Client` and `Shared/Streaming` carry
almost all of them. `SwiftyJS` (20 files, 4k lines) adds three more sites.

So the port is: vendor both as local SwiftPM packages under `Prism/Vendor/`, lower
their `platforms:` to `.iOS(.v15)`, and shim those sites with a monotonic clock over
`CACurrentMediaTime()`, `Task.sleep(nanoseconds:)` and an `NSLock` box. SABR can be
excluded for the first pass — the classic `streamingData` path needs `Shared/Cipher`,
`Shared/PoToken`, `Shared/Client`, `Shared/Core` and the format selector only.

That is a multi-build exercise, so it waits for the search probe to come back green.

## Order of work

1. **Browse + search UI** on top of the existing client — this is provably useful
   without touching playback, and it validates the API key and response shapes.
2. **Streaming playback** through the same `LocalPlayer` graph: the engine already
   takes an `AVAudioFile`, and a downloaded/cached segment is just a file. Streaming
   needs `AVPlayer` or a byte-range-fed `AVAudioFile`, so the queue type grows a
   source enum: `.local(URL)` / `.remote(RemoteTrack)`.
3. **Downloads** — the local half of this app is already a full player, so a
   downloaded track is simply a track.
4. **Account** — the only part that needs a login (and cookies), and the only part
   that can be deferred indefinitely without hurting.
