import SwiftUI

@main
struct PrismApp: App {
    var body: some Scene {
        WindowGroup {
            ShellView()
                // The client is a dark, artwork-driven surface for now;
                // the light theme arrives with the theme system.
                .preferredColorScheme(.dark)
        }
    }
}
