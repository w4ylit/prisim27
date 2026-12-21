import Foundation

/// A thumbs rating the listener gave a track on this phone.
///
/// Local only: the rating is kept in `UserDefaults` and changes nothing on YouTube Music.
/// Sending it to the account waits for captured requests that verify the endpoints.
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
    private let key = "prism.trackRatings"

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([String: LikeStatus].self, from: data) {
            ratings = decoded
        }
    }

    func status(for trackID: String) -> LikeStatus {
        ratings[trackID] ?? .indifferent
    }

    func isLiked(_ trackID: String) -> Bool { status(for: trackID) == .like }
    func isDisliked(_ trackID: String) -> Bool { status(for: trackID) == .dislike }

    /// Tapping the rating a track already has clears it. Returns the rating it had before.
    @discardableResult
    func toggle(_ target: LikeStatus, for trackID: String) -> LikeStatus {
        let previous = status(for: trackID)
        let next: LikeStatus = previous == target ? .indifferent : target
        if next == .indifferent {
            ratings.removeValue(forKey: trackID)
        } else {
            ratings[trackID] = next
        }
        persist()
        return previous
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(ratings) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}
