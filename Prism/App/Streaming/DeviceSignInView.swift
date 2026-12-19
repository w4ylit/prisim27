import SwiftUI

/// The device-flow sheet: a code, a URL, and a spinner until Google says yes.
///
/// The listener never types a password into this app. They type eight characters
/// into a browser they already trust, which is the point.
struct DeviceSignInView: View {
    @Environment(\.presentationMode) private var presentation

    @State private var code: YouTubeAuth.Code?
    @State private var status = "Asking Google for a code…"
    @State private var failed = false
    @State private var cancelled = false

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Sign in without a password")
                        .font(Theme.title(17))
                        .foregroundColor(Theme.textPrimary)

                    Text("Open this page on any device you already trust, enter the code, and approve. Nothing is typed into this app.")
                        .font(Theme.body(12))
                        .foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if let code {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(code.verificationURL)
                                .font(Theme.mono(11))
                                .foregroundColor(Theme.textTertiary)
                            Text(code.userCode)
                                .font(Theme.display(30))
                                .tracking(3)
                                .foregroundColor(Theme.accent)
                            HStack(spacing: 8) {
                                ProgressView().scaleEffect(0.7)
                                Text(status)
                                    .font(Theme.micro(10))
                                    .foregroundColor(Theme.textTertiary)
                                    .lineLimit(2)
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .panel(radius: Theme.corner)
                    } else {
                        HStack(spacing: 8) {
                            ProgressView().scaleEffect(0.7)
                            Text(status)
                                .font(Theme.micro(10))
                                .foregroundColor(Theme.textTertiary)
                        }
                    }

                    if failed {
                        Button("Try again") { start() }
                            .font(Theme.detail(13))
                            .foregroundColor(Theme.accent)

                        // If Google will not do a device flow for this client, the
                        // web-view route is the one that works today, and saying so
                        // here saves the trip back to Settings.
                        Text("If this keeps failing, close this and use “Or sign in in a web view” — Google decides which clients may use a code, not the app.")
                            .font(Theme.micro(9))
                            .foregroundColor(Theme.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.vertical, 14)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("YouTube Music")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarItems(trailing: Button("Cancel") {
                cancelled = true
                presentation.wrappedValue.dismiss()
            })
        }
        .navigationViewStyle(.stack)
        .onAppear(perform: start)
    }

    private func start() {
        failed = false
        code = nil
        status = "Asking Google for a code…"

        Task {
            do {
                let requested = try await YouTubeAuth.requestCode()
                guard !cancelled else { return }
                code = requested
                status = "Waiting for approval…"
                try await YouTubeAuth.waitForAuthorisation(requested)
                guard !cancelled else { return }
                status = "Signed in"
                presentation.wrappedValue.dismiss()
            } catch {
                guard !cancelled else { return }
                failed = true
                status = error.localizedDescription
                Trace.mark("auth.device failed: \(error.localizedDescription.prefix(40))")
            }
        }
    }
}
