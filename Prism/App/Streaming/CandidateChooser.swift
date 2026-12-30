import Foundation

/// When the catalogue offers more than one recording that could be the song, ask.
///
/// The matcher's job is to refuse a wrong recording; the owner's addition is the case between
/// the two extremes — two candidates that both pass the gates, both over the floor, within a
/// hair of each other. There is no information left in the metadata to separate them, and
/// picking the higher number is how "the right song, the wrong version" happened in the first
/// place. So the app stops and shows them.
///
/// The question is a suspended `await`, not a callback: the resolution that asked is waiting on
/// this continuation exactly as it would wait on a network call, so no caller needs to know that
/// a person can be in the middle of the chain. Every way out of the ask resumes it — a choice,
/// a tap outside, or the timer that runs out if the phone is in a pocket and nobody is looking.
@MainActor
final class CandidateChooser: ObservableObject {
    static let shared = CandidateChooser()

    struct Option: Identifiable, Hashable {
        let id: String
        let song: SaavnSong
    }

    struct Question: Identifiable {
        let id = UUID()
        /// What was asked for, in the catalogue's words, so the popup can say what it is about.
        let title: String
        let artist: String
        let options: [Option]
    }

    /// How long a question stays up. Long enough to read four rows and choose, short enough
    /// that a phone in a pocket is playing something again by the end of it.
    private let patience: UInt64 = 20_000_000_000

    @Published private(set) var question: Question?
    private var waiting: CheckedContinuation<SaavnSong?, Never>?
    private var token = UUID()

    private init() {}

    /// Asks, and returns the recording that was picked. `nil` means nobody picked: the caller
    /// plays the best match, which is what it would have done before there was a chooser.
    func ask(track: RemoteTrack, options: [SourceMatcher.Match]) async -> SaavnSong? {
        guard options.count > 1 else { return options.first?.song }

        // One question at a time. A second resolution arriving while the first is on screen
        // plays the best match rather than replacing the popup under the listener's thumb.
        if question != nil { return options.first?.song }

        let asking = Question(
            title: track.title,
            artist: track.artist,
            options: options.map { Option(id: $0.song.id, song: $0.song) }
        )
        let mine = UUID()
        token = mine

        return await withCheckedContinuation { continuation in
            waiting = continuation
            question = asking

            let wait = patience
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: wait)
                guard let self, self.token == mine else { return }
                self.answer(self.question?.options.first?.song)
            }
        }
    }

    func choose(_ option: Option) {
        answer(option.song)
    }

    /// A tap outside the card. Not a refusal — the best match plays, the question just goes away.
    func dismiss() {
        answer(question?.options.first?.song)
    }

    private func answer(_ song: SaavnSong?) {
        guard let waiting else { return }
        self.waiting = nil
        question = nil
        token = UUID()
        waiting.resume(returning: song)
    }
}
