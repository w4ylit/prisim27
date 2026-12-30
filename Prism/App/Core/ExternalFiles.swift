import Foundation

/// Songs the person added from where they already are.
///
/// The app keeps a security-scoped bookmark to each file rather than a copy, so the song is
/// played from the place it was chosen and the file is never duplicated into the app. A
/// bookmark survives relaunches; the access it grants is opened again each time the library
/// is read, and is held for the rest of the session.
enum ExternalFiles {
    private static let key = "prism.external.bookmarks.v1"

    /// Stores a bookmark for a file the person picked. Returns false when the file cannot be
    /// bookmarked or is already known.
    @discardableResult
    static func add(_ url: URL) -> Bool {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else {
            return false
        }
        var list = stored()
        let known = list.contains { existing in
            resolve(existing)?.path == url.path
        }
        guard !known else { return false }
        list.append(data)
        UserDefaults.standard.set(list, forKey: key)
        return true
    }

    /// Every added file that still resolves. Access is opened for each one, which is what lets
    /// the player read it outside the app's own folder.
    static func resolved() -> [URL] {
        var urls: [URL] = []
        var list = stored()
        var changed = false
        for (index, data) in list.enumerated() {
            guard let url = resolve(data) else { continue }
            _ = url.startAccessingSecurityScopedResource()
            urls.append(url)
            // A bookmark that has gone stale is renewed while the file is still reachable, so
            // the next launch does not lose the song.
            if isStale(data), let renewed = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
                list[index] = renewed
                changed = true
            }
        }
        if changed { UserDefaults.standard.set(list, forKey: key) }
        return urls
    }

    /// Forgets a file. The file itself is left where it is: it was never the app's to delete.
    static func remove(_ url: URL) {
        var list = stored()
        list.removeAll { resolve($0)?.path == url.path }
        UserDefaults.standard.set(list, forKey: key)
    }

    private static func stored() -> [Data] {
        UserDefaults.standard.array(forKey: key) as? [Data] ?? []
    }

    private static func resolve(_ data: Data) -> URL? {
        var stale = false
        return try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
    }

    private static func isStale(_ data: Data) -> Bool {
        var stale = false
        _ = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        return stale
    }
}
