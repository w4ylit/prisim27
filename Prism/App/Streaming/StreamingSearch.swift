import SwiftUI

/// Debounced catalogue search for the Search screen.
///
/// One request per pause in typing, cancelled the moment the query moves on, so
/// a slow answer can never overwrite a newer one. Local results stay instant —
/// this only fills the section underneath them.
@MainActor
final class StreamingSearch: ObservableObject {
    enum State: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var results: [SaavnSong] = []

    private var task: Task<Void, Never>?
    private var lastQuery = ""

    /// Short queries are not worth a round trip; two characters is where
    /// YouTube Music itself starts returning anything useful.
    static let minimumLength = 2

    func update(query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != lastQuery else { return }
        lastQuery = trimmed
        task?.cancel()

        guard trimmed.count >= Self.minimumLength else {
            results = []
            state = .idle
            return
        }

        state = .loading
        task = Task { [weak self] in
            // Debounce: the network is only touched once typing pauses.
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            do {
                // JioSaavn first because it hands out a directly playable URL.
                // InnerTube (YouTube Music) stays for the catalogue work that
                // needs cipher + PO token; see docs/STREAMING.md.
                let found = try await JioSaavn.search(trimmed)
                guard !Task.isCancelled else { return }
                self?.results = found
                self?.state = .loaded
            } catch {
                guard !Task.isCancelled else { return }
                self?.results = []
                self?.state = .failed(error.localizedDescription)
            }
        }
    }

    func clear() {
        task?.cancel()
        task = nil
        lastQuery = ""
        results = []
        state = .idle
    }
}

/// A remote result row. Deliberately the same shape as `TrackRow` so the list
/// does not jump when the catalogue section appears under the local one.
struct RemoteTrackRow: View {
    let track: SaavnSong
    var isBusy = false

    var body: some View {
        HStack(spacing: 12) {
            RemoteArtwork(url: track.artworkURL, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title)
                    .font(Theme.title(15))
                    .foregroundColor(Theme.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(Theme.body(12))
                    .foregroundColor(Theme.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if isBusy {
                ProgressView().scaleEffect(0.7)
            } else if track.duration > 0 {
                Text(Fmt.time(track.duration))
                    .font(Theme.mono(10))
                    .foregroundColor(Theme.textTertiary)
            }
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }

    private var subtitle: String {
        [track.artist, track.album]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}

/// `AsyncImage` with the app's placeholder and corner radius.
struct RemoteArtwork: View {
    let url: URL?
    var size: CGFloat = 44

    var body: some View {
        Group {
            if let url {
                AsyncImage(url: url, transaction: Transaction(animation: .none)) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().aspectRatio(contentMode: .fill)
                    case .failure:
                        placeholder
                    case .empty:
                        placeholder.overlay(ProgressView().scaleEffect(0.6))
                    @unknown default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [Theme.panelLift, Theme.panel],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "music.note")
                .font(.system(size: size * 0.3, weight: .semibold))
                .foregroundColor(Theme.textTertiary)
        }
    }
}
