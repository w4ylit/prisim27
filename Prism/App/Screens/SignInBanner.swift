import SwiftUI

// BitChord's sign-in banner (Common.kt's SignInBanner, GPL-3.0), in Prism's own style. It opens
// the sign-in page: the listener either pastes a sign-in value or signs in on the website.

/// Shown on Home while the listener is signed out.
struct SignInBanner: View {
    @State private var showChoice = false

    var body: some View {
        Button {
            showChoice = true
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sign in to YouTube Music")
                        .font(Theme.title(15))
                        .foregroundColor(Theme.textPrimary)
                        .lineLimit(1)
                    Text("Personalised recommendations, your playlists and history")
                        .font(Theme.body(12))
                        .foregroundColor(Theme.textSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 6)
                Text("Sign in")
                    .font(Theme.detail(13))
                    .foregroundColor(Theme.background)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Theme.accent))
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .panel(radius: Theme.corner)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressShrinkStyle())
        .accessibilityIdentifier("home.signInBanner")
        .sheet(isPresented: $showChoice) {
            SignInChoiceView()
        }
    }
}

/// The sign-in page: two ways in, each opening the sign-in view that already exists.
struct SignInChoiceView: View {
    @State private var showToken = false
    @State private var showWeb = false

    var body: some View {
        NavigationView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Choose how to sign in to YouTube Music. Your password is never typed into this app.")
                    .font(Theme.body(13))
                    .foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                choice(icon: "key.fill", title: "Paste a sign-in value",
                       detail: "Copy the value from your browser's developer tools and paste it here.") {
                    showToken = true
                }
                choice(icon: "globe", title: "Sign in on the website",
                       detail: "Sign in to YouTube Music on a web page inside the app.") {
                    showWeb = true
                }
                Spacer(minLength: 0)
            }
            .padding(Theme.gutter)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Sign in")
            .navigationBarTitleDisplayMode(.inline)
        }
        .navigationViewStyle(.stack)
        .sheet(isPresented: $showToken) {
            TokenSignInView()
        }
        .sheet(isPresented: $showWeb) {
            SignInView()
        }
    }

    private func choice(icon: String, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundColor(Theme.accent)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(Theme.title(15))
                        .foregroundColor(Theme.textPrimary)
                        .lineLimit(1)
                    Text(detail)
                        .font(Theme.body(12))
                        .foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.textTertiary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .panel(radius: Theme.corner)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressShrinkStyle())
    }
}
