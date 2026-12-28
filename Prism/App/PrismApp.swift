import SwiftUI
import Perception

@main
struct PrismApp: App {
    @StateObject private var app = AppState()
    @StateObject private var library = LocalLibrary()
    @State private var player = LocalPlayer()
    @ObservedObject private var network = NetworkStatus.shared
    @ObservedObject private var downloads = DownloadStore.shared

    var body: some Scene {
        WindowGroup {
            RootShell()
                .environmentObject(app)
                .environmentObject(library)
                .environment(player)
                .environmentObject(network)
                .environmentObject(downloads)
                .environmentObject(YouTubeSession.shared)
                .onAppear {
                    // AsyncImage goes through URLSession.shared, so a shared
                    // URLCache is what makes Home's previews survive a tab
                    // change instead of being fetched again cell by cell.
                    URLCache.shared = URLCache(
                        memoryCapacity: 64 * 1024 * 1024,
                        diskCapacity: 512 * 1024 * 1024,
                        diskPath: "prism.art"
                    )
                }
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
