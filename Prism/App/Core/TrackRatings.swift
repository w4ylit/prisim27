import Foundation

/// A thumbs rating the listener gave a track.
///
/// Kept on the phone so the buttons answer at once, and sent to the account when there is one, so
/// the likes and dislikes are the ones YouTube Music shows. A rating the account states on a page
/// the listener opens is taken from it (`adopt`), so the phone and the account agree.
enum LikeStatus: String, Codable {
    case like, dislike, indifferent
}

/// Whether a dislike should move on to the next track.
enum DislikeSkipPolicy {
    /// Only when the tap *sets* a new dislike on the track that is playing. Tapping an
    /// existing dislike again undoes it, and undoing must not skip.
    static func shouldSkip(previous: LikeStatus, targetID: String, currentID: String?) -> Bool {
        previous != .dislike && targetID == currentID
    }
}

final class TrackRatings: ObservableObject {
    static let shared = TrackRatings()

    @Published private(set) var ratings: [String: LikeStatus] = [:]
    /// Ratings whose push has not been answered yet. An older answer from the account must not undo
    /// a tap that has not reached it.
    private var pending: Set<String> = []
    private let storageKey = "prism.trackRatings"

    private init() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([String: LikeStatus].self, from: data) {
            ratings = decoded
        }
    }

    /// The key a rating is kept under: the YouTube video id when there is one. A streamed song plays
    /// first from a placeholder and then from a file, and only the video id is the same for both.
    static func key(for track: Track) -> String {
        PlayHistory.videoID(for: track) ?? track.id
    }

    func status(for trackID: String) -> LikeStatus {
        ratings[trackID] ?? .indifferent
    }

    /// A track's rating. The video id is tried first, then the track's own id, which is where a
    /// rating from before the video id was known was kept. Without this, a song the account already
    /// liked showed as not liked when it started.
    func status(for track: Track) -> LikeStatus {
        if let known = ratings[Self.key(for: track)] { return known }
        return ratings[track.id] ?? .indifferent
    }

    func isLiked(_ track: Track) -> Bool { status(for: track) == .like }
    func isDisliked(_ track: Track) -> Bool { status(for: track) == .dislike }

    /// Taps the rating a track already has to clear it. Returns the rating it had before.
    ///
    /// On an account the new rating is also sent to YouTube Music. If the account refuses, the tap
    /// is undone, so the buttons never show a rating the account does not have.
    @discardableResult
    func rate(_ target: LikeStatus, for track: Track) -> LikeStatus {
        let key = Self.key(for: track)
        let previous = status(for: key)
        let next: LikeStatus = previous == target ? .indifferent : target
        write(next, for: key)

        guard let videoID = PlayHistory.videoID(for: track) else { return previous }
        pending.insert(videoID)
        Task {
            var failure: String?
            if await YouTubeWrite.hasAccount() {
                failure = await YouTubeLikes.push(next, videoID: videoID)
            }
            await MainActor.run {
                self.pending.remove(videoID)
                if let failure {
                    Trace.mark("rating refused: \(failure)")
                    if self.status(for: key) == next {
                        self.write(previous, for: key)
                    }
                }
            }
        }
        return previous
    }

    /// Takes the ratings YouTube Music states on a page the listener has opened. Nothing is sent
    /// back, because this is the account's answer and not a tap. Safe from any thread.
    static func adopt(_ votes: [String: LikeStatus]) {
        guard !votes.isEmpty else { return }
        DispatchQueue.main.async {
            shared.applyRemote(votes)
        }
    }

    private func applyRemote(_ votes: [String: LikeStatus]) {
        for (id, remote) in votes where !pending.contains(id) {
            if status(for: id) != remote {
                write(remote, for: id)
            }
        }
    }

    private func write(_ value: LikeStatus, for key: String) {
        if value == .indifferent {
            ratings.removeValue(forKey: key)
        } else {
            ratings[key] = value
        }
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(ratings) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}
