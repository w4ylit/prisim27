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

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Text(status)
                        .font(Theme.micro(10))
                        .tracking(0.6)
                        .foregroundColor(Theme.textTertiary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.vertical, 6)

                WebPanel(onCookies: { header, label in
                    session.adopt(cookieHeader: header, label: label)
                    if session.isSignedIn {
                        status = "Signed in"
                        presentation.wrappedValue.dismiss()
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
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 15_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.0 Mobile/15E148 Safari/604.1"
        view.isOpaque = false
        view.backgroundColor = .clear
        if let url = URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&continue=https://music.youtube.com") {
            view.load(URLRequest(url: url))
        }
        return view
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
                let relevant = cookies.filter { $0.domain.contains("youtube.com") || $0.domain.contains("google.com") }
                let header = relevant
                    .map { "\($0.name)=\($0.value)" }
                    .joined(separator: "; ")
                guard header.contains("SAPISID=") || header.contains("__Secure-3PAPISID=") else { return }
                let label = relevant.first { $0.name == "SID" }?.domain
                DispatchQueue.main.async { self.onCookies(header, label) }
            }
        }
    }
}
