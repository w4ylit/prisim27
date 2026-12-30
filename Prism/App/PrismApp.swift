import SwiftUI
import Perception

@main
struct PrismApp: App {
    @StateObject private var app = AppState()
    @StateObject private var library = LocalLibrary()
    @State private var player = LocalPlayer()
    @ObservedObject private var network = NetworkStatus.shared
    @ObservedObject private var downloads = DownloadStore.shared

    init() {
        // The GET metadata the listener sees (and artist photos that load through AsyncImage) share
        // URLCache's 64 MB disk; covers have their own 192 MB in `ContentCache`, so the two together are
        // 256 MB. Songs have their own 256 MB in StreamCache. POST requests (InnerTube) are not cached here.
        URLCache.shared = URLCache(
            memoryCapacity: 16 * 1024 * 1024,
            diskCapacity: 64 * 1024 * 1024,
            diskPath: "prism.art"
        )
    }

    var body: some Scene {
        WindowGroup {
            RootShell()
                .environmentObject(app)
                .environmentObject(library)
                .environment(player)
                .environmentObject(network)
                .environmentObject(downloads)
                .environmentObject(YouTubeSession.shared)
                .preferredColorScheme(.dark)
                .onAppear {
                    Trace.startWatchdog()
                    network.start()
                    // Downloads belong to the library before the first scan
                    // finishes, so an offline launch already has something to play.
                    library.mergeDownloads(downloads.tracks)
                    library.scan()
                    // The BitChord resolver is created before the add-ons are warmed, so it is ready first.
                    BitChordYouTube.warm()
                    StreamCache.shared.warmAddons()
                }
                // At launch the network is often still coming up, so the add-ons are warmed again
                // as soon as it is.
                .onChange(of: network.isOnline) { online in
                    if online { StreamCache.shared.warmAddons() }
                }
        }
    }
}
