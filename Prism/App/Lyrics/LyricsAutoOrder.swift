import Foundation
import Combine

/// The order the Auto provider asks its sources in. Only the four sources Auto has always used are in
/// it. The Trop sources stay out of Auto, as before; they are chosen one at a time from the picker.
final class LyricsAutoOrder: ObservableObject {
    static let shared = LyricsAutoOrder()

    static let autoSources: [OnlineLyricsProvider] = [.betterLyrics, .lrclib, .simpMusic, .limusic]
    private static let key = "prism.lyrics.autoOrder.v1"

    @Published private(set) var order: [OnlineLyricsProvider]

    private init() {
        let saved = (UserDefaults.standard.stringArray(forKey: Self.key) ?? [])
            .compactMap(OnlineLyricsProvider.init(rawValue:))
        let known = saved.filter { Self.autoSources.contains($0) }
        order = known + Self.autoSources.filter { !known.contains($0) }
    }

    /// Moves one source up (-1) or down (+1). Ignored at either end.
    func move(_ provider: OnlineLyricsProvider, by step: Int) {
        guard let index = order.firstIndex(of: provider) else { return }
        let target = index + step
        guard order.indices.contains(target) else { return }
        order.swapAt(index, target)
        UserDefaults.standard.set(order.map(\.rawValue), forKey: Self.key)
    }
}
