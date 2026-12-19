import XCTest
@testable import Prism

final class MP4ProbeTests: XCTestCase {
    private func box(_ type: String, _ payload: Data) -> Data {
        var data = Data()
        var size = UInt32(payload.count + 8).bigEndian
        data.append(Data(bytes: &size, count: 4))
        data.append(type.data(using: .ascii)!)
        data.append(payload)
        return data
    }

    private func file(codec: String, drm: Bool = false) -> Data {
        let entry = box(codec, Data(repeating: 0, count: 28))
        var count = UInt32(1).bigEndian
        var stsdPayload = Data(repeating: 0, count: 4)  // version + flags
        stsdPayload.append(Data(bytes: &count, count: 4))
        stsdPayload.append(entry)

        var moov = box("stbl", box("stsd", stsdPayload))
        moov = box("minf", moov)
        moov = box("mdia", moov)
        moov = box("trak", moov)
        if drm {
            moov = box("moov", moov + "sinf".data(using: .ascii)! + Data(repeating: 0, count: 4))
        } else {
            moov = box("moov", moov)
        }

        let ftyp = box("ftyp", "M4A ".data(using: .ascii)! + Data(repeating: 0, count: 4) + "isom".data(using: .ascii)!)
        return ftyp + moov
    }

    func testFindsOpusInsideM4A() throws {
        let info = try XCTUnwrap(MP4Probe.parse(file(codec: "Opus")))
        XCTAssertTrue(info.codecs.contains("Opus"))
        let explanation = try XCTUnwrap(info.explanation)
        XCTAssertTrue(explanation.contains("Opus"))
        XCTAssertTrue(explanation.contains("no Opus decoder"))
    }

    func testAACExplainsNothing() throws {
        let info = try XCTUnwrap(MP4Probe.parse(file(codec: "mp4a")))
        XCTAssertEqual(info.codecs, ["mp4a"])
        XCTAssertNil(info.explanation)
    }

    func testFairPlayIsNamed() throws {
        let info = try XCTUnwrap(MP4Probe.parse(file(codec: "mp4a", drm: true)))
        XCTAssertTrue(info.drm)
        XCTAssertTrue(try XCTUnwrap(info.explanation).contains("protected"))
    }

    func testGarbageReturnsNil() {
        XCTAssertNil(MP4Probe.parse(Data([0, 1, 2, 3, 4])))
    }
}
