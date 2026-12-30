import SwiftUI

/// The link that opens a page the player handed over, on the tab the listener is on.
///
/// Every tab holds one, and it is only active while its own tab is selected. So an artist or an
/// album opened from the player is pushed onto the screen the listener was already on, as Metrolist
/// does, instead of jumping to another tab.
struct PendingPageLink: View {
    let tab: ShellTab
    @EnvironmentObject private var app: AppState

    var body: some View {
        NavigationLink(isActive: pending) {
            if let request = app.pendingPage {
                // Keyed by the request, so a new page is built fresh and not the one left behind.
                PageDestination(request: request)
                    .id(request.id)
            }
        } label: {
            EmptyView()
        }
        .frame(width: 0, height: 0)
        .hidden()
    }

    private var pending: Binding<Bool> {
        Binding(
            get: { app.pendingPage != nil && app.pendingTab == tab },
            set: { open in if !open { app.pendingPage = nil } }
        )
    }
}
