import Foundation

/// Home's order and Speed Dial, after Metrolist's `HomeShelfBuilder`.
///
/// Metrolist puts the shelves people use most at the top, in a fixed order: Speed Dial, Keep
/// listening, Quick picks, Forgotten favourites, New releases, Charts, Album charts, then the
/// rest. YouTube Music localises the titles, so shelves are matched by their words. A shelf that
/// matches nothing keeps the place YouTube gave it, after the ones that do.
enum HomeShelfOrder {
    private static let rules: [(words: [String], rank: Int)] = [
        (["keep listening"], 1),
        (["quick picks", "top picks"], 2),
        (["forgotten"], 3),
        (["new release"], 4),
        (["trending", "charts", "most viewed"], 5),
        (["album"], 6),
        (["similar"], 7),
        (["playlist", "mix"], 8),
    ]

    private static let unmatchedRank = 9

    static func rank(_ title: String) -> Int {
        let lowered = title.lowercased()
        for rule in rules where rule.words.contains(where: { lowered.contains($0) }) {
            return rule.rank
        }
        return unmatchedRank
    }

    /// The shelves in Metrolist's order. Shelves with the same rank keep YouTube's order.
    static func sorted(_ shelves: [HomeShelf]) -> [HomeShelf] {
        shelves.enumerated()
            .sorted { lhs, rhs in
                let left = rank(lhs.element.title)
                let right = rank(rhs.element.title)
                return left != right ? left < right : lhs.offset < rhs.offset
            }
            .map { $0.element }
    }

    /// Speed Dial: the items of the shelves, in the order above, each shown once. Metrolist draws
    /// these from the same shelves, so a song is never shown twice on the same screen.
    static func speedDial(from shelves: [HomeShelf], limit: Int = 12) -> [HomeItem] {
        var seen = Set<String>()
        var result: [HomeItem] = []
        for shelf in HomeShelfOrder.sorted(shelves) {
            for item in shelf.items {
                let key = item.videoID ?? item.browseID ?? item.id
                guard seen.insert(key).inserted else { continue }
                result.append(item)
                if result.count == limit { return result }
            }
        }
        return result
    }
}
