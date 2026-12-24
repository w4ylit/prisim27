import SwiftUI
import UIKit

/// Signs in by pasting the account's cookie value from YouTube Music. Nothing is typed as a
/// password, and the pasted text is not written to the log.
struct TokenSignInView: View {
    @Environment(\.presentationMode) private var presentation
    @ObservedObject private var session = YouTubeSession.shared
    @State private var text = ""
    @State private var message: String?

    var body: some View {
        NavigationView {
            VStack(alignment: .leading, spacing: 14) {
                Text("In a browser where you are signed in to music.youtube.com, open the developer tools, pick any request to music.youtube.com, and copy the value of its cookie header. Paste it here.")
                    .font(Theme.body(13))
                    .foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                TextEditor(text: $text)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(Theme.textPrimary)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .padding(8)
                    .frame(height: 170)
                    .background(Theme.panel)
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                HStack(spacing: 12) {
                    Button("Paste") {
                        text = UIPasteboard.general.string ?? ""
                        message = nil
                    }
                    .font(Theme.detail(14))
                    .foregroundColor(Theme.accent)

                    Spacer(minLength: 0)

                    Button("Sign in") { submit() }
                        .font(Theme.detail(14))
                        .foregroundColor(Theme.accent)
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let message {
                    Text(message)
                        .font(Theme.micro(11))
                        .foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(Theme.gutter)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Sign in with a token")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Cancel") { presentation.wrappedValue.dismiss() }
                        .font(Theme.detail(13))
                        .foregroundColor(Theme.accent)
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func submit() {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Copied from the developer tools, the line often starts with "cookie:". That label is not
        // part of the value.
        if value.lowercased().hasPrefix("cookie:") {
            value = String(value.dropFirst("cookie:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard value.contains("SAPISID=") || value.contains("__Secure-3PAPISID=") else {
            message = "That does not contain a sign-in cookie. Copy the whole cookie value from a request to music.youtube.com."
            return
        }
        session.adopt(cookieHeader: value, label: nil)
        if session.isSignedIn {
            Trace.mark("signin: token accepted")
            text = ""
            presentation.wrappedValue.dismiss()
        } else {
            message = "YouTube Music did not accept that. Copy a fresh cookie value while signed in."
        }
    }
}
