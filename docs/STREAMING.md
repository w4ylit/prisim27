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

Not built yet: browse, library, playlists, account, and **playback**.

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
