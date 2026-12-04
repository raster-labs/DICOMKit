import XCTest
@testable import DICOMCore

final class DICOMCoreV330Tests: XCTestCase {

    // MARK: - 1-bit & 32-bit RLECodec

    func testRLE1BitPackedRoundTrip() throws {
        let rows = 8
        let columns = 12
        // 8 * 12 = 96 bits = 12 packed bytes
        let original = Data([0xAA, 0x55, 0xF0, 0x0F, 0xFF, 0x00, 0xC3, 0x3C, 0x81, 0x7E, 0x12, 0x34])
        let desc = PixelDataDescriptor(
            rows: rows,
            columns: columns,
            numberOfFrames: 1,
            bitsAllocated: 1,
            bitsStored: 1,
            highBit: 0,
            isSigned: false,
            samplesPerPixel: 1,
            photometricInterpretation: .monochrome2
        )

        let codec = RLECodec()
        let encoded = try codec.encodeFrame(original, descriptor: desc, frameIndex: 0, configuration: .default)
        XCTAssertGreaterThan(encoded.count, 64)

        let decoded = try codec.decodeFrame(encoded, descriptor: desc, frameIndex: 0)
        XCTAssertEqual(decoded, original)

        // Also test multi-frame encode(_:descriptor:configuration:)
        let twoFrames = original + original
        let desc2 = PixelDataDescriptor(
            rows: rows,
            columns: columns,
            numberOfFrames: 2,
            bitsAllocated: 1,
            bitsStored: 1,
            highBit: 0,
            isSigned: false,
            samplesPerPixel: 1,
            photometricInterpretation: .monochrome2
        )
        let frames = try codec.encode(twoFrames, descriptor: desc2, configuration: .default)
        XCTAssertEqual(frames.count, 2)
        XCTAssertEqual(try codec.decodeFrame(frames[0], descriptor: desc2, frameIndex: 0), original)
        XCTAssertEqual(try codec.decodeFrame(frames[1], descriptor: desc2, frameIndex: 1), original)
    }

    func testRLE32BitMonochromeAndRGBRoundTrip() throws {
        let rows = 4
        let columns = 4
        var mono = Data(capacity: rows * columns * 4)
        for i in 0..<(rows * columns) {
            let v: UInt32 = 0x1020_3000 &+ UInt32(i * 17)
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { mono.append(contentsOf: $0) }
        }
        let monoDesc = PixelDataDescriptor(
            rows: rows,
            columns: columns,
            numberOfFrames: 1,
            bitsAllocated: 32,
            bitsStored: 32,
            highBit: 31,
            isSigned: false,
            samplesPerPixel: 1,
            photometricInterpretation: .monochrome2
        )
        let codec = RLECodec()
        let encodedMono = try codec.encodeFrame(mono, descriptor: monoDesc, frameIndex: 0, configuration: .default)
        let decodedMono = try codec.decodeFrame(encodedMono, descriptor: monoDesc, frameIndex: 0)
        XCTAssertEqual(decodedMono, mono)

        // 32-bit RGB (12 segments)
        var rgb = Data(capacity: rows * columns * 3 * 4)
        for i in 0..<(rows * columns * 3) {
            let v: UInt32 = UInt32(0x0102_0300) &+ UInt32(i)
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { rgb.append(contentsOf: $0) }
        }
        let rgbDesc = PixelDataDescriptor(
            rows: rows,
            columns: columns,
            numberOfFrames: 1,
            bitsAllocated: 32,
            bitsStored: 32,
            highBit: 31,
            isSigned: false,
            samplesPerPixel: 3,
            photometricInterpretation: .rgb,
            planarConfiguration: 0
        )
        let encodedRGB = try codec.encodeFrame(rgb, descriptor: rgbDesc, frameIndex: 0, configuration: .default)
        let decodedRGB = try codec.decodeFrame(encodedRGB, descriptor: rgbDesc, frameIndex: 0)
        XCTAssertEqual(decodedRGB, rgb)
    }

    func testPixelDecodeLimitsOptIn1BitAnd32Bit() throws {
        let desc1 = PixelDataDescriptor(
            rows: 8, columns: 8, numberOfFrames: 1,
            bitsAllocated: 1, bitsStored: 1, highBit: 0,
            isSigned: false, samplesPerPixel: 1, photometricInterpretation: .monochrome2
        )
        let limits = PixelDecodeLimits.default
        XCTAssertThrowsError(try limits.validate(Data([0x01]), descriptor: desc1, frameIndex: 0))
        XCTAssertNoThrow(try limits.validate(Data([0x01]), descriptor: desc1, frameIndex: 0, allowOneBit: true))

        let desc32 = PixelDataDescriptor(
            rows: 8, columns: 8, numberOfFrames: 1,
            bitsAllocated: 32, bitsStored: 32, highBit: 31,
            isSigned: false, samplesPerPixel: 1, photometricInterpretation: .monochrome2
        )
        XCTAssertThrowsError(try limits.validate(Data([0x01]), descriptor: desc32, frameIndex: 0))
        XCTAssertNoThrow(try limits.validate(Data([0x01]), descriptor: desc32, frameIndex: 0, allow32Bit: true))
    }

    // MARK: - Progressive SOF2 & Legacy SOF/SOS Component ID Normalization

    func testJPEGFrameEnvelopeAdmitsSOF2AndMultiScan() throws {
        // Build a synthetic minimal progressive SOF2 JPEG with 6 scans (> 4 inline slots)
        var jpeg = Data([0xFF, 0xD8]) // SOI
        // SOF2 (0xC2): Lf = 8 + 3*1 = 11, P = 8, Y = 8, X = 8, Nf = 1, C1=1, HV=0x11, Tq=0
        jpeg.append(contentsOf: [0xFF, 0xC2, 0x00, 0x0B, 0x08, 0x00, 0x08, 0x00, 0x08, 0x01, 0x01, 0x11, 0x00])
        // Scan 1: DC scan (Ss=0, Se=0)
        jpeg.append(contentsOf: [0xFF, 0xDA, 0x00, 0x08, 0x01, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00])
        // Scans 2..6: AC progressive scans
        for i in 0..<5 {
            let ss = UInt8(1 + i * 10)
            let se = UInt8(min(63, Int(ss) + 9))
            jpeg.append(contentsOf: [0xFF, 0xDA, 0x00, 0x08, 0x01, 0x01, 0x00, ss, se, 0x00, 0x00])
        }
        jpeg.append(contentsOf: [0xFF, 0xD9]) // EOI

        let envelope = try JPEGFrameEnvelope.parse(jpeg, jpegLS: false)
        XCTAssertEqual(envelope.process, 0xC2)
        XCTAssertEqual(envelope.scanCount, 6)
        XCTAssertTrue(envelope.hasValidProgressiveScans)
    }

    func testJPEGInterchangeFormatNormalizesLegacySOFSOSMismatch() throws {
        // Monochrome SOF0 declares component ID 1, but legacy scanner SOS uses component ID 0
        var mono = Data([0xFF, 0xD8])
        mono.append(contentsOf: [0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x00, 0x08, 0x00, 0x08, 0x01, 0x01, 0x11, 0x00])
        mono.append(contentsOf: [0xFF, 0xDA, 0x00, 0x08, 0x01, 0x00, 0x00, 0x00, 0x3F, 0x00, 0x00])
        mono.append(contentsOf: [0xFF, 0xD9])

        XCTAssertThrowsError(try JPEGFrameEnvelope.parse(mono, jpegLS: false))
        let normalizedMono = JPEGInterchangeFormat.normalizingLegacySOFSOSComponentIDs(mono)
        XCTAssertNotNil(normalizedMono)
        let parsedMono = try JPEGFrameEnvelope.parse(try XCTUnwrap(normalizedMono), jpegLS: false)
        XCTAssertEqual(parsedMono.components.count, 1)

        // 3-component SOF0 declares [1,2,3], SOS uses [0,1,2]
        var color = Data([0xFF, 0xD8])
        color.append(contentsOf: [
            0xFF, 0xC0, 0x00, 0x11, 0x08, 0x00, 0x08, 0x00, 0x08, 0x03,
            0x01, 0x11, 0x00, 0x02, 0x11, 0x00, 0x03, 0x11, 0x00
        ])
        color.append(contentsOf: [
            0xFF, 0xDA, 0x00, 0x0C, 0x03,
            0x00, 0x00, 0x01, 0x11, 0x02, 0x11,
            0x00, 0x3F, 0x00, 0x00
        ])
        color.append(contentsOf: [0xFF, 0xD9])

        let normalizedColor = JPEGInterchangeFormat.normalizingLegacySOFSOSComponentIDs(color)
        XCTAssertNotNil(normalizedColor)
        let parsedColor = try JPEGFrameEnvelope.parse(try XCTUnwrap(normalizedColor), jpegLS: false)
        XCTAssertEqual(parsedColor.components.count, 3)
    }

    func testReferencedWaveformChannelsTagConstant() {
        XCTAssertEqual(Tag.referencedWaveformChannels, Tag(group: 0x0040, element: 0xA0B0))
    }
}
