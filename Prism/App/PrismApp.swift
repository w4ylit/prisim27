import SwiftUI

@main
struct PrismApp: App {
    @StateObject private var app = AppState()
    @StateObject private var library = LocalLibrary()
    @StateObject private var player = LocalPlayer()

    var body: some Scene {
        WindowGroup {
            RootShell()
                .environmentObject(app)
                .environmentObject(library)
                .environmentObject(player)
                .preferredColorScheme(.dark)
                .onAppear {
                    Trace.startWatchdog()
                    library.scan()
                }
        }
    }
}
