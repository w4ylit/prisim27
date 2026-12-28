import SwiftUI

/// Debounced catalogue search for the Search screen.
///
/// One request per pause in typing, cancelled the moment the query moves on, so
/// a slow answer can never overwrite a newer one. Local results stay instant —
/// this only fills the section underneath them.
///
/// The scope is part of the query now. Changing between All, Songs, Albums and Artists
/// used to re-filter a list that had already been narrowed to songs, which is why the
/// other three tabs were empty; the scope is sent to YouTube Music as a search filter, so
/// each one answers with what it was asked for.
@MainActor
final class StreamingSearch: ObservableObject {
    enum State: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var results: [RemoteSearchItem] = []
    /// The card YouTube Music puts above everything else: the one thing it considers the
    /// answer to the query, which is usually the artist or the album and not a song.
    /// Asked for separately because the song search is filtered to songs, and the card
    /// does not survive that filter. Only shown in "All".
    @Published private(set) var top: YouTubeTopResult?

    private var task: Task<Void, Never>?
    /// Query, filter and whether the card was wanted, as one key: a scope change has to
    /// look like a different search, or the debounce swallows it.
    private var lastKey = ""

    /// Short queries are not worth a round trip; two characters is where
    /// YouTube Music itself starts returning anything useful.
    static let minimumLength = 2

    func update(query: String, filter: String? = nil, kind: RemoteKind? = nil, wantsTop: Bool = true) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = trimmed + "|" + (filter ?? "-") + "|" + (wantsTop ? "card" : "list")
        guard key != lastKey else { return }
        lastKey = key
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
            // The card is asked for while the list is being fetched, not after it: it is a
            // second request by necessity, and waiting for one answer before starting the
            // other would feel like two searches.
            // The type is written out: a ternary over `Task { }` and `nil` is the kind of
            // expression inference gets wrong once and then costs a build.
            let cardTask: Task<YouTubeTopResult?, Never>? = wantsTop
                ? Task { try? await YouTubeTop.result(for: trimmed) }
                : nil
            do {
                // The catalogue is YouTube Music: that is what the owner wants
                // to browse. Playback is a separate step — see SourceMatcher.
                var items = try await TubeBridge.rows(trimmed, kind: kind, prismFilter: filter)
                // The scope is enforced here as well as on the wire. A filter YouTube Music
                // ignores still returns *something*, and in the Albums tab that something
                // was a list of songs — which is exactly what "the tabs do not work" looked
                // like. A mismatch is filtered out, never shown.
                if let wanted = kind {
                    items = items.filter { $0.kind == wanted }
                }
                // And if the filtered answer came back with nothing of the right kind, it is
                // asked again without the filter and narrowed here.
                if items.isEmpty, filter != nil, !TubeBridge.isOn {
                    let unfiltered = try await TubeBridge.rows(trimmed, kind: kind, prismFilter: nil)
                    items = kind.map { wanted in unfiltered.filter { $0.kind == wanted } } ?? unfiltered
                }
                let card = await cardTask?.value ?? nil
                guard !Task.isCancelled else { return }
                Trace.mark("search \(items.count) rows for \(trimmed.prefix(16)): \(items.prefix(3).map { String($0.title.prefix(14)) }.joined(separator: ", "))")
                self?.results = items
                self?.top = card
                self?.state = .loaded
            } catch {
                guard !Task.isCancelled else { return }
                Trace.mark("search failed for \(trimmed.prefix(16)): \(error.localizedDescription.prefix(80))")
                self?.results = []
                self?.top = nil
                self?.state = .failed(error.localizedDescription)
            }
        }
    }

    func clear() {
        task?.cancel()
        task = nil
        lastKey = ""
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
    var isExplicit = false

    init(track: RemoteTrack, isBusy: Bool = false, note: String? = nil) {
        title = track.title
        isExplicit = track.isExplicit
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
                HStack(spacing: 6) {
                    // Before the name, as the listener's cue. The "E" matches the candidate chooser.
                    if isExplicit {
                        Text("E")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundColor(.black.opacity(0.8))
                            .padding(.horizontal, 3)
                            .padding(.vertical, 1)
                            .background(
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(Color.white.opacity(0.75))
                            )
                            .accessibilityLabel("Explicit")
                    }
                    Text(title)
                        .font(Theme.title(15))
                        .foregroundColor(Theme.textPrimary)
                        .lineLimit(1)
                }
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
