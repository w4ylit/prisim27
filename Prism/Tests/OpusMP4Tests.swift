import XCTest
@testable import Prism

/// The demuxer is pure logic over bytes, so it can be tested without a device,
/// without a decoder, and without a real Opus file.
final class OpusMP4Tests: XCTestCase {
    private func box(_ type: String, _ payload: Data) -> Data {
        var data = Data()
        var size = UInt32(payload.count + 8).bigEndian
        data.append(Data(bytes: &size, count: 4))
        data.append(type.data(using: .ascii)!)
        data.append(payload)
        return data
    }

    private func u32(_ value: UInt32) -> Data {
        var big = value.bigEndian
        return Data(bytes: &big, count: 4)
    }

    private func u16(_ value: UInt16) -> Data {
        var big = value.bigEndian
        return Data(bytes: &big, count: 2)
    }

    /// A minimal Opus-in-MP4: one chunk holding every packet, a dOps header,
    /// and the three boxes that define where each packet lives.
    private func fixture(
        sizes: [UInt32],
        chunkOffset: UInt32 = 1_000,
        channels: UInt8 = 2,
        preSkip: UInt16 = 312
    ) -> Data {
        var dOps = Data([0, channels])
        dOps.append(u16(preSkip))
        dOps.append(u32(48_000))       // input sample rate
        dOps.append(u16(0))            // output gain
        dOps.append(Data([0]))         // channel mapping family

        // 28 bytes of audio sample entry fields, then the child box.
        var entryContent = Data(repeating: 0, count: 28)
        entryContent.append(box("dOps", dOps))
        let entry = box("Opus", entryContent)

        var stsdPayload = u32(0)       // version + flags
        stsdPayload.append(u32(1))     // entry count
        stsdPayload.append(entry)
        let stsd = box("stsd", stsdPayload)

        var stszPayload = u32(0)
        stszPayload.append(u32(0))     // constant size, 0 = use the table
        stszPayload.append(u32(UInt32(sizes.count)))
        for size in sizes { stszPayload.append(u32(size)) }
        let stsz = box("stsz", stszPayload)

        var stscPayload = u32(0)
        stscPayload.append(u32(1))
        stscPayload.append(u32(1))                     // first chunk
        stscPayload.append(u32(UInt32(sizes.count)))   // samples per chunk
        stscPayload.append(u32(1))                     // description index
        let stsc = box("stsc", stscPayload)

        var stcoPayload = u32(0)
        stcoPayload.append(u32(1))
        stcoPayload.append(u32(chunkOffset))
        let stco = box("stco", stcoPayload)

        let stbl = box("stbl", stsd + stsz + stsc + stco)
        let minf = box("minf", stbl)
        let mdia = box("mdia", minf)
        let trak = box("trak", mdia)
        return box("moov", trak)
    }

    func testReadsChannelsAndPreSkip() throws {
        let track = try XCTUnwrap(OpusMP4.parse(fixture(sizes: [100, 100, 100])))
        XCTAssertEqual(track.channels, 2)
        XCTAssertEqual(track.preSkip, 312)
        XCTAssertEqual(track.packetCount, 3)
    }

    func testPacketOffsetsAccumulate() throws {
        let track = try XCTUnwrap(OpusMP4.parse(fixture(sizes: [100, 250, 80], chunkOffset: 1_000)))
        XCTAssertEqual(track.packetOffsets, [1_000, 1_100, 1_350])
        XCTAssertEqual(track.packetSizes, [100, 250, 80])
    }

    /// Constant-size files store one number instead of a table.
    func testConstantSampleSize() throws {
        var data = fixture(sizes: [1, 1, 1], chunkOffset: 500)
        _ = data  // the constant-size path is exercised below with a hand-built box
        var stszPayload = u32(0)
        stszPayload.append(u32(240))   // every packet is 240 bytes
        stszPayload.append(u32(3))
        let stsz = box("stsz", stszPayload)

        var stcoPayload = u32(0)
        stcoPayload.append(u32(1))
        stcoPayload.append(u32(500))
        let stco = box("stco", stcoPayload)

        var stscPayload = u32(0)
        stscPayload.append(u32(1))
        stscPayload.append(u32(1))
        stscPayload.append(u32(3))
        stscPayload.append(u32(1))
        let stsc = box("stsc", stscPayload)

        var dOps = Data([0, 2])
        dOps.append(u16(0))
        dOps.append(u32(48_000))
        dOps.append(u16(0))
        dOps.append(Data([0]))
        var entryContent = Data(repeating: 0, count: 28)
        entryContent.append(box("dOps", dOps))
        var stsdPayload = u32(0)
        stsdPayload.append(u32(1))
        stsdPayload.append(box("Opus", entryContent))
        let stsd = box("stsd", stsdPayload)

        let stbl = box("stbl", stsd + stsz + stsc + stco)
        let moov = box("moov", box("trak", box("mdia", box("minf", stbl))))

        let track = try XCTUnwrap(OpusMP4.parse(moov))
        XCTAssertEqual(track.packetOffsets, [500, 740, 980])
        XCTAssertEqual(track.packetSizes, [240, 240, 240])
    }

    func testRejectsNonOpusFile() {
        var entryContent = Data(repeating: 0, count: 28)
        var stsdPayload = u32(0)
        stsdPayload.append(u32(1))
        stsdPayload.append(box("mp4a", entryContent))
        let stbl = box("stbl", box("stsd", stsdPayload))
        let moov = box("moov", box("trak", box("mdia", box("minf", stbl))))
        XCTAssertNil(OpusMP4.parse(moov))
    }

    func testGarbageIsNil() {
        XCTAssertNil(OpusMP4.parse(Data([0, 0, 0, 8, 0x6d, 0x6f, 0x6f, 0x76])))
    }
}
