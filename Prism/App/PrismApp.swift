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
        // One cache for what the listener sees: covers, artist photos and the GET metadata behind
        // them. Set before the first request, so nothing lands in the old cache. 256 MB on disk, as
        // the owner asked; songs have their own 256 MB in StreamCache. POST requests (InnerTube
        // metadata) are not cached by URLCache.
        URLCache.shared = URLCache(
            memoryCapacity: 16 * 1024 * 1024,
            diskCapacity: 256 * 1024 * 1024,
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
                    StreamCache.shared.warmAddons()
                }
        }
    }
}
