import SwiftUI

/// One number for the bottom of every page.
///
/// The shell draws the tab bar and the mini player **over** the page, so a page's scroll view
/// has to stop short of them. Until now the height was declared in `RootShell.overlaySpace`
/// and applied one level up, at the tab, and every screen then picked its own extra air: 12 on
/// Home, 16 in Downloads, 20 on an artist, 28 in Stats. A page pushed from a tab only kept its
/// reservation if the inset survived `NavigationView`, which is the mechanism that has already
/// failed in this codebase twice — both attempts are documented in the comments it left behind.
/// Sheets got nothing at all.
///
/// This reserves it **inside the page** and takes the height from the shell through the
/// environment: one number, one place, nothing to inherit, and the same result in a sheet (where
/// nothing floats over the page, so the breath is all it needs).
enum BottomInset {
    /// Air between the last row of content and whatever floats over it.
    static let breath: CGFloat = 12

    /// `RootShell` floats the chrome this far above the safe-area boundary
    /// (`.padding(.bottom, 4)`), applied *after* the height is measured, so it is never counted
    /// unless it is added here.
    static let float: CGFloat = 4
}

private struct ShellChromeKey: EnvironmentKey {
    /// Zero means nothing floats over this page: a sheet, the player, or a pushed page that
    /// somehow did not inherit the shell's figure.
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// What the shell covers at the bottom of a tab, written by `RootShell`.
    var shellChromeHeight: CGFloat {
        get { self[ShellChromeKey.self] }
        set { self[ShellChromeKey.self] = newValue }
    }
}

/// Which edge a page is drawn against.
enum PageBottom {
    /// A tab, or any page pushed from one: the bar and the mini player float over it.
    case underChrome
    /// The player: it ignores the bottom safe area and draws to the screen edge, so it has to
    /// clear the home indicator by hand.
    case fullBleed
}

private struct BottomInsetReader<Content: View>: View {
    @Environment(\.shellChromeHeight) private var chrome
    let edge: PageBottom
    let breath: CGFloat
    let content: Content

    /// The home-indicator height, read again once layout has run. The first read happens while
    /// the sheet is being built, before the window has settled its insets, so the first open
    /// used the wrong padding until the page was closed and opened again.
    @State private var screenBottom: CGFloat = 0

    /// Bumped on every recalculation so the reserve is rebuilt, not reused from the last visit.
    @State private var generation = 0

    private var height: CGFloat {
        switch edge {
        case .underChrome:
            // Zero outside the shell: a sheet already clears the home indicator itself, so all
            // it needs is the breath.
            return chrome > 0 ? chrome + breath : breath
        case .fullBleed:
            return screenBottom + breath
        }
    }

    var body: some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear
                .frame(height: height)
                // Keeps the workbench's "inset" readout honest with the new number.
                .background(Measure(key: "inset", out: \.measuredInset))
                .id(generation)
        }
        // Every time the page is entered the reserve is worked out again. The mini player may
        // have started or stopped while the page was away (a song played from another page),
        // so it is recalculated on entry, once more after the dock's spring settles, and when
        // the shell reports a new chrome height.
        .onAppear { recalculate() }
        .onChange(of: chrome) { _ in recalculate() }
    }

    private func recalculate() {
        screenBottom = ScreenMetrics.bottomInset
        generation += 1
        DispatchQueue.main.async {
            screenBottom = ScreenMetrics.bottomInset
            generation += 1
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            generation += 1
        }
    }
}

extension View {
    /// The bottom of a page, reserved once.
    ///
    /// Put it on the page's `ScrollView`, or on the `VStack` that fills a page with no scroll
    /// view. Never on the content *inside* a scroll view: as a safe-area inset it stops the
    /// scroll content above the strip while `Theme.background` keeps painting to the edge
    /// underneath, which is what makes the bar read as floating rather than as a footer.
    func bottomContentInset(
        _ edge: PageBottom = .underChrome,
        breath: CGFloat = BottomInset.breath
    ) -> some View {
        BottomInsetReader(edge: edge, breath: breath, content: self)
    }
}
