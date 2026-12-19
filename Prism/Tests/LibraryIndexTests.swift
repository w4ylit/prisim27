import XCTest
@testable import Prism

/// The index is the difference between an instant library and a few seconds of
/// silence on launch, so its two rules get tested: a snapshot survives a round
/// trip, and artwork is stored once per album and put back on load.
final class LibraryIndexTests: XCTestCase {
    private func track(path: String, album: String, artwork: Data?) -> Track {
        Track(
            url: URL(fileURLWithPath: path),
            title: "Title",
            artist: "Artist",
            album: album,
            duration: 210,
            sampleRate: 44_100,
            bitDepth: 16,
            bitrateKbps: 980,
            format: "FLAC",
            artworkData: artwork,
            sizeBytes: 12_345,
            replayGainTrack: -6.4,
            replayGainAlbum: nil
        )
    }

    func testSnapshotRoundTrip() throws {
        let location = FileManager.default.temporaryDirectory
            .appendingPathComponent("index-\(UUID().uuidString).plist")
        defer { try? FileManager.default.removeItem(at: location) }

        let cover = Data([0xFF, 0xD8, 0xFF, 0x00])
        var stripped = track(path: "/Music/a.flac", album: "Record", artwork: cover)
        stripped.artworkData = nil

        let snapshot = LibraryIndex.Snapshot(
            version: 1,
            stamps: ["/Music/a.flac": "1234-5678"],
            tracks: [stripped],
            artwork: ["Record": cover]
        )
        LibraryIndex.save(snapshot, to: location)

        let reloaded = try XCTUnwrap(LibraryIndex.load(from: location))
        XCTAssertEqual(reloaded.stamps["/Music/a.flac"], "1234-5678")
        XCTAssertEqual(reloaded.tracks.count, 1)
        XCTAssertNil(reloaded.tracks[0].artworkData, "tracks are stored without artwork")

        let rehydrated = LibraryIndex.rehydrate(reloaded)
        XCTAssertEqual(rehydrated[0].artworkData, cover, "the album's cover is put back")
        XCTAssertEqual(rehydrated[0].replayGainTrack, -6.4)
    }

    func testArtworkIsStoredOncePerAlbum() throws {
        let cover = Data([1, 2, 3])
        var first = track(path: "/Music/a.flac", album: "Record", artwork: cover)
        var second = track(path: "/Music/b.flac", album: "Record", artwork: cover)
        first.artworkData = nil
        second.artworkData = nil

        let snapshot = LibraryIndex.Snapshot(
            version: 1,
            stamps: [:],
            tracks: [first, second],
            artwork: ["Record": cover]
        )
        XCTAssertEqual(snapshot.artwork.count, 1)
        let rehydrated = LibraryIndex.rehydrate(snapshot)
        XCTAssertEqual(rehydrated[0].artworkData, cover)
        XCTAssertEqual(rehydrated[1].artworkData, cover)
    }

    func testMissingFileIsNoSnapshot() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("nope-\(UUID()).plist")
        XCTAssertNil(LibraryIndex.load(from: missing))
    }

    func testStampChangesWithFile() throws {
        let location = FileManager.default.temporaryDirectory.appendingPathComponent("stamp-\(UUID()).flac")
        try Data([0]).write(to: location)
        defer { try? FileManager.default.removeItem(at: location) }

        let before = LibraryIndex.stamp(for: location)
        try Data([0, 1, 2]).write(to: location)
        let after = LibraryIndex.stamp(for: location)
        XCTAssertNotEqual(before, after, "a re-tagged file must be re-read")
    }
}
