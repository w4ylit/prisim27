import SwiftUI
import WebKit

/// Signing in the way BitChord does: the real YouTube Music site in a web view,
/// the account's own login page, and the cookies it leaves behind.
///
/// No password ever passes through this app, and no Google OAuth client has to be
/// registered. What comes out is the same thing the browser has: a session, which
/// `YouTubeSession` turns into an `Authorization` header.
struct SignInView: View {
    @Environment(\.presentationMode) private var presentation
    @ObservedObject private var session = YouTubeSession.shared
    @State private var status = "Sign in with your Google account"
    @State private var checking = false

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Text(session.verified == false ? "Your saved sign-in has expired. Sign in again." : status)
                        .font(Theme.micro(10))
                        .letterSpacing(0.6)
                        .foregroundColor(Theme.textTertiary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.vertical, 6)

                WebPanel(onCookies: { header, label in
                    // The page reports cookies after every load, so one check runs at a time.
                    guard !checking else { return }
                    session.adopt(cookieHeader: header, label: label)
                    guard session.isSignedIn else { return }
                    checking = true
                    status = "Checking with YouTube Music…"
                    Task { @MainActor in
                        let result = await session.checkAdopted()
                        checking = false
                        switch result {
                        case .accepted:
                            status = "Signed in"
                            presentation.wrappedValue.dismiss()
                        case .rejected:
                            status = "YouTube Music did not sign this account in. Try again."
                        case .unreachable:
                            status = "Could not reach YouTube Music to check. Try again."
                        }
                    }
                })
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("YouTube Music")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarItems(trailing: Button("Cancel") {
                presentation.wrappedValue.dismiss()
            })
        }
        .navigationViewStyle(.stack)
        .onAppear(perform: adoptStoredSession)
    }

    /// The site's cookies survive a restart, so usually there is nothing to sign
    /// in to — the session is already there and this sheet has no reason to show
    /// a login page. Asking for a password every time was a property of the sheet,
    /// not of the account.
    private func adoptStoredSession() {
        WKWebsiteDataStoreHolder.store.httpCookieStore.getAllCookies { cookies in
            let header = YouTubeSession.header(from: cookies)
            guard header.contains("SAPISID=") || header.contains("__Secure-3PAPISID=") else { return }
            DispatchQueue.main.async {
                session.adopt(cookieHeader: header, label: nil)
                if session.isSignedIn {
                    Trace.mark("signin: stored session reused")
                    presentation.wrappedValue.dismiss()
                }
            }
        }
    }
}

/// The web view itself. It keeps the site's own cookies between launches, so the
/// account survives a restart even before any request has been made.
private struct WebPanel: UIViewRepresentable {
    var onCookies: (String, String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCookies: onCookies) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStoreHolder.store
        // Desktop layout to match the user agent: a phone-shaped login page inside
        // a web view is exactly the shape Google is suspicious of.
        configuration.defaultWebpagePreferences.preferredContentMode = .desktop
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15"
        view.isOpaque = false
        view.backgroundColor = .clear
        let url = URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&continue=https://music.youtube.com")
        // A reinstall empties the web view's cookies, but the Keychain still holds the sign-in. Those
        // cookies go back into the web view first, so the page opens already signed in and only needs
        // a tap. The page loads once they are all there.
        let cookies = Self.savedCookies()
        guard !cookies.isEmpty else {
            if let url { view.load(URLRequest(url: url)) }
            return view
        }
        let jar = configuration.websiteDataStore.httpCookieStore
        var pending = cookies.count
        for cookie in cookies {
            jar.setCookie(cookie) {
                pending -= 1
                if pending == 0, let url {
                    Trace.mark("signin: seeded \(cookies.count) saved cookies (\(Self.cookieNames(cookies)))")
                    view.load(URLRequest(url: url))
                }
            }
        }
        return view
    }

    /// Cookie names only, for the trace: never the values.
    static func cookieNames(_ cookies: [HTTPCookie]) -> String {
        let names = Set(cookies.map { $0.name })
        let key = ["SID", "SAPISID", "__Secure-3PSID", "__Secure-3PAPISID", "HSID", "SSID"]
            .map { "\($0) \(names.contains($0) ? "yes" : "no")" }
        return key.joined(separator: ", ")
    }

    /// The saved sign-in as web cookies, for the Google and YouTube domains. Session cookies are
    /// given a long life, because the Keychain copy is the one that outlives the app.
    static func savedCookies() -> [HTTPCookie] {
        guard let header = YouTubeSession.shared.savedCookieHeader else { return [] }
        let expires = Date().addingTimeInterval(60 * 60 * 24 * 365)
        var cookies: [HTTPCookie] = []
        for pair in header.components(separatedBy: ";") {
            let parts = pair.trimmingCharacters(in: .whitespaces).split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            for domain in [".google.com", ".youtube.com"] {
                if let cookie = HTTPCookie(properties: [
                    .domain: domain,
                    .path: "/",
                    .name: String(parts[0]),
                    .value: String(parts[1]),
                    .secure: "TRUE",
                    .expires: expires,
                ]) {
                    cookies.append(cookie)
                }
            }
        }
        return cookies
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.onCookies = onCookies
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var onCookies: (String, String?) -> Void

        init(onCookies: @escaping (String, String?) -> Void) {
            self.onCookies = onCookies
        }

        /// The account is signed in when the session cookies appear. Reading them
        /// after every load is cheap, and it means the dismissal does not depend on
        /// a particular URL being reached — Google's flow has several.
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            harvest(from: webView)
        }

        private func harvest(from webView: WKWebView) {
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self else { return }
                let header = YouTubeSession.header(from: cookies)
                guard header.contains("SAPISID=") || header.contains("__Secure-3PAPISID=") else { return }
                let label = cookies.first { $0.name == "SID" && $0.domain.contains("youtube") }?.domain
                DispatchQueue.main.async { self.onCookies(header, label) }
            }
        }
    }
}
