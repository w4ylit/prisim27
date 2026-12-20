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
    @Published private(set) var results: [RemoteTrack] = []
    /// The card YouTube Music puts above everything else: the one thing it considers the
    /// answer to the query, which is usually the artist or the album and not a song.
    /// Asked for separately because the song search is filtered to songs, and the card
    /// does not survive that filter.
    @Published private(set) var top: YouTubeTopResult?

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
            top = nil
            state = .idle
            return
        }

        state = .loading
        task = Task { [weak self] in
            // Debounce: the network is only touched once typing pauses.
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            do {
                // The catalogue is YouTube Music: that is what the owner wants
                // to browse. Playback is a separate step — see SourceMatcher.
                //
                // The card is asked for at the same time, not after: it is a second
                // request by necessity, and a search that waited for one answer before
                // starting the other would feel like two.
                async let songs = InnerTube.search(trimmed)
                async let card = YouTubeTop.result(for: trimmed)
                let found = try await songs
                // A card that fails is not a search that failed: the list is the answer,
                // the card is the better answer, and it is allowed to be missing.
                var topResult: YouTubeTopResult?
                do { topResult = try await card } catch { topResult = nil }
                guard !Task.isCancelled else { return }
                self?.results = found
                self?.top = topResult
                self?.state = .loaded
            } catch {
                guard !Task.isCancelled else { return }
                self?.results = []
                self?.top = nil
                self?.state = .failed(error.localizedDescription)
            }
        }
    }

    func clear() {
        task?.cancel()
        task = nil
        lastQuery = ""
        results = []
        top = nil
        state = .idle
    }
}

/// A catalogue row. Source-agnostic on purpose: YouTube supplies the catalogue,
/// another source supplies the audio, and the row should look identical either
/// way.
struct RemoteTrackRow: View {
    let title: String
    let subtitle: String
    let duration: TimeInterval
    let artworkURL: URL?
    var isBusy = false
    var note: String?

    init(track: RemoteTrack, isBusy: Bool = false, note: String? = nil) {
        title = track.title
        subtitle = [track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " · ")
        duration = track.duration
        artworkURL = track.artworkURL
        self.isBusy = isBusy
        self.note = note
    }

    var body: some View {
        HStack(spacing: 12) {
            RemoteArtwork(url: artworkURL, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(Theme.title(15))
                    .foregroundColor(Theme.textPrimary)
                    .lineLimit(1)
                Text(note ?? subtitle)
                    .font(Theme.body(12))
                    .foregroundColor(note == nil ? Theme.textSecondary : Theme.accent)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if isBusy {
                ProgressView().scaleEffect(0.7)
            } else if duration > 0 {
                Text(Fmt.time(duration))
                    .font(Theme.mono(10))
                    .foregroundColor(Theme.textTertiary)
            }
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }
}

/// `AsyncImage` with the app's placeholder and corner radius.
struct RemoteArtwork: View {
    let url: URL?
    var size: CGFloat = 44
    var radius: CGFloat = 8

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
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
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
