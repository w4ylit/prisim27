# SwiftyTube, vendored for Prism

Source: github.com/SwiftyMedia/SwiftyTube at tag v0.1.8 (commit b1bcda0), and github.com/SwiftyMedia/SwiftyJS at 0.0.1. Both GPL-3.0 (`LICENSE.txt`).

Changes made for Prism's iOS 15 floor (the upstream manifests say iOS 17):

- `Package.swift` (both packages): platforms lowered to iOS 15 / macOS 12. SwiftyTube depends on SwiftyJS by local path.
- `Shared/Core/iOS15Compat.swift` (SwiftyTube, public `Duration`; SwiftyJS has an internal copy): stand-ins for `Duration` and `ContinuousClock`, and `Task.sleep(for:)`, which are iOS 16+.
- `Shared/Client/InnerTubeClient+Notifications.swift`: `Data.firstRange(of:)` (iOS 16) changed to `Data.range(of:)`.

Nothing else was edited. Upstream tests and project files were not vendored.
- `Music/Client/PrismMusicSearch.swift` (added): `PrismMusicSearch.items(query:filter:)`, the one public search call Prism uses. It wraps the internal `musicSearchNode` and the shelf and item parsers.
- `Music/Client/PrismMusicExplore.swift` (added): `PrismMusicExplore.sections()`, the Explore page's shelves for Prism's Discover tab.
- `Shared/Core/iOS15Compat.swift`: added `Duration.milliseconds(Int64)` and `ContinuousClock.Instant.advanced(by:)`. The Sabr code needed them for the iOS 15 build.
- `Shared/Streaming/Sabr/SabrResponseBody.swift`: `Task.sleep(until:clock:)` (iOS 16) replaced with the shim's `Task.sleep(for:)` on the time left to the deadline.
