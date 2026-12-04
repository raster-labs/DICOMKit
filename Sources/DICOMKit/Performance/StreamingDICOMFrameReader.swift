//
// StreamingDICOMFrameReader.swift
// DICOMKit
//
// O(1)-memory random-access streaming DICOM multi-frame reader using POSIX pread(2).
// Supports multi-gigabyte files (>256 MiB) by parsing only the header prefix up to
// Pixel Data (7FE0,0010) and reading individual frames directly via native offsets,
// Extended Offset Table (7FE0,0001)/(7FE0,0002), Basic Offset Table, or lazily indexed
// encapsulated fragments with fstat invariance validation on every read.
//

#if canImport(Darwin) || canImport(Glibc)
import Foundation
import DICOMCore
import Synchronization
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// O(1)-memory streaming multi-frame DICOM reader backed by `pread(2)`.
public final class StreamingDICOMFrameReader: Sendable {
    public enum PixelLocation: Sendable, Equatable {
        /// Uncompressed pixel data starting at `dataOffset` with total byte length `byteLength`.
        case native(dataOffset: Int64, byteLength: Int64, isBigEndian: Bool)
        /// Encapsulated pixel data starting at the BOT item tag (`botItemOffset`), with
        /// `botPayloadOffset`, `botByteLength`, and `firstFragmentOffset` (after BOT item).
        case encapsulated(
            botPayloadOffset: Int64,
            botByteLength: Int64,
            firstFragmentOffset: Int64,
            pixelDataEndOffset: Int64
        )
    }

    public struct FileIdentity: Sendable, Equatable {
        public let device: UInt64
        public let inode: UInt64
        public let size: Int64
        public let mtimeSec: Int64
        public let mtimeNsec: Int64
    }

    public let url: URL
    public let fileIdentity: FileIdentity
    public let fileMetaInformation: DataSet
    public let metadata: DataSet
    public let transferSyntaxUID: String
    public let numberOfFrames: Int
    public let pixelLocation: PixelLocation

    private let fd: Int32
    private let eotOffsetsData: Data?
    private let eotLengthsData: Data?
    private let cachedFrameFragmentRanges: Mutex<[[Range<Int64>]]?>

    /// Opens a Part 10 DICOM file for O(1) streaming frame access without loading pixel data into RAM.
    public init(url: URL, maximumHeaderBytes: Int = 32 * 1024 * 1024) throws {
        self.url = url
        let opened = open(url.path, O_RDONLY)
        guard opened >= 0 else {
            throw DICOMError.parsingFailed("StreamingDICOMFrameReader: unable to open \(url.path) (errno \(errno))")
        }
        var shouldClose = true
        defer { if shouldClose { close(opened) } }

        let identity = try Self.statIdentity(fd: opened)
        guard identity.size >= 132 else {
            throw DICOMError.parsingFailed("StreamingDICOMFrameReader: file shorter than 132-byte Part 10 header")
        }
        let magic = try Self.preadExact(fd: opened, offset: 128, count: 4)
        guard magic == Data([0x44, 0x49, 0x43, 0x4D]) else {
            throw DICOMError.parsingFailed("StreamingDICOMFrameReader: missing DICM preamble")
        }

        // Walk Group 0002 to locate transfer syntax and dataset start
        let scanCap = Int(min(identity.size, Int64(max(65_536, maximumHeaderBytes))))
        let (datasetStart, tsUID) = try Self.scanFileMeta(fd: opened, fileSize: identity.size)
        let isExplicit = tsUID != TransferSyntax.implicitVRLittleEndian.uid
        let isBigEndian = tsUID == TransferSyntax.explicitVRBigEndian.uid

        // Scan top-level elements from datasetStart until (7FE0,0010)
        let scan = try Self.scanTopLevelUntilPixelData(
            fd: opened,
            datasetStart: datasetStart,
            fileSize: identity.size,
            maximumHeaderBytes: scanCap,
            isExplicitVR: isExplicit,
            isBigEndian: isBigEndian
        )

        // Parse header prefix (everything before 7FE0,0010) using DICOMFile.read
        let headerBytes = try Self.preadExact(fd: opened, offset: 0, count: Int(scan.pixelDataTagOffset))
        let parsedHeader = try DICOMFile.read(
            from: headerBytes,
            force: false,
            options: ParsingOptions(mode: .metadataOnly)
        )

        let framesStr = parsedHeader.dataSet.string(for: .numberOfFrames)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "1"
        let parsedFrames = max(1, Int(framesStr) ?? 1)

        self.fd = opened
        self.fileIdentity = identity
        self.fileMetaInformation = parsedHeader.fileMetaInformation
        self.metadata = parsedHeader.dataSet
        self.transferSyntaxUID = tsUID
        self.numberOfFrames = parsedFrames
        self.pixelLocation = scan.location
        self.eotOffsetsData = parsedHeader.dataSet[Tag(group: 0x7FE0, element: 0x0001)]?.valueData
        self.eotLengthsData = parsedHeader.dataSet[Tag(group: 0x7FE0, element: 0x0002)]?.valueData
        self.cachedFrameFragmentRanges = Mutex(nil)
        shouldClose = false
    }

    deinit {
        close(fd)
    }

    /// Reads the raw bytes of one frame (`0..<numberOfFrames`) in O(1) memory, checking
    /// file identity invariance before and after reading.
    public func readFrameData(
        at frameIndex: Int,
        nativeFrameByteCount: Int? = nil,
        maximumBytes: Int = 64 * 1024 * 1024,
        cancellation: DICOMCancellation = .never
    ) throws -> Data {
        if let failure = cancellation.failure { throw failure }
        try Task.checkCancellation()
        guard frameIndex >= 0, frameIndex < numberOfFrames else {
            throw DICOMError.parsingFailed("StreamingDICOMFrameReader: frame index \(frameIndex) out of bounds 0..<\(numberOfFrames)")
        }
        try verifyIdentity()

        let out: Data
        switch pixelLocation {
        case let .native(dataOffset, byteLength, _):
            let rows = Int(metadata.uint16(for: .rows) ?? 0)
            let cols = Int(metadata.uint16(for: .columns) ?? 0)
            let spp = Int(metadata.uint16(for: .samplesPerPixel) ?? 1)
            let bitsAlloc = Int(metadata.uint16(for: .bitsAllocated) ?? 8)
            let (pixelEnd, pixelEndOverflow) = dataOffset.addingReportingOverflow(byteLength)
            guard !pixelEndOverflow, byteLength >= 0, pixelEnd <= fileIdentity.size else {
                throw DICOMError.parsingFailed("StreamingDICOMFrameReader: native pixel data range exceeds EOF")
            }

            if nativeFrameByteCount == nil && bitsAlloc == 1 {
                guard rows > 0, cols > 0, spp == 1 else {
                    throw DICOMError.parsingFailed("StreamingDICOMFrameReader: invalid 1-bit image dimensions")
                }
                let (pixelsPerFrame, pixOverflow) = rows.multipliedReportingOverflow(by: cols)
                guard !pixOverflow, pixelsPerFrame > 0 else {
                    throw DICOMError.limitExceeded("StreamingDICOMFrameReader: 1-bit frame pixel count overflow")
                }
                let frameBytes = (pixelsPerFrame - 1) / 8 + 1
                guard frameBytes > 0, frameBytes <= maximumBytes else {
                    throw DICOMError.limitExceeded("StreamingDICOMFrameReader: native frame (\(frameBytes) B) exceeds cap \(maximumBytes) B")
                }
                if pixelsPerFrame % 8 == 0 || numberOfFrames == 1 {
                    let (relOff, offOverflow) = Int64(frameIndex).multipliedReportingOverflow(by: Int64(frameBytes))
                    let (frameOffset, addOverflow) = dataOffset.addingReportingOverflow(relOff)
                    let (frameEnd, endOverflow) = frameOffset.addingReportingOverflow(Int64(frameBytes))
                    guard !offOverflow, !addOverflow, !endOverflow, frameOffset >= dataOffset, frameEnd <= pixelEnd else {
                        throw DICOMError.parsingFailed("StreamingDICOMFrameReader: native 1-bit frame \(frameIndex) exceeds pixel data length")
                    }
                    out = try Self.preadExact(fd: fd, offset: frameOffset, count: frameBytes)
                } else {
                    // PS3.5 Section 8.1.1: 1-bit multi-frame frames are packed consecutively bit-by-bit
                    let (startBit, bitMulOverflow) = Int64(frameIndex).multipliedReportingOverflow(by: Int64(pixelsPerFrame))
                    let (endBit, bitAddOverflow) = startBit.addingReportingOverflow(Int64(pixelsPerFrame))
                    guard !bitMulOverflow, !bitAddOverflow, endBit > startBit else {
                        throw DICOMError.limitExceeded("StreamingDICOMFrameReader: 1-bit frame bit offset overflow")
                    }
                    let firstByte = startBit / 8
                    let bitShift = Int(startBit % 8)
                    let lastByte = (endBit - 1) / 8
                    let readByteCount64 = lastByte - firstByte + 1
                    let (readStart, rsOverflow) = dataOffset.addingReportingOverflow(firstByte)
                    let (readEnd, reOverflow) = readStart.addingReportingOverflow(readByteCount64)
                    guard !rsOverflow, !reOverflow, readEnd <= pixelEnd, let readByteCount = Int(exactly: readByteCount64) else {
                        throw DICOMError.parsingFailed("StreamingDICOMFrameReader: bit-packed 1-bit frame \(frameIndex) exceeds pixel data length")
                    }
                    let raw = try Self.preadExact(fd: fd, offset: readStart, count: readByteCount)
                    var unpacked = Data(count: frameBytes)
                    for i in 0..<frameBytes {
                        let lo = raw[i] >> bitShift
                        let hi: UInt8 = (bitShift > 0 && i + 1 < raw.count) ? (raw[i + 1] << (8 - bitShift)) : 0
                        unpacked[i] = lo | hi
                    }
                    let remBits = pixelsPerFrame % 8
                    if remBits != 0, frameBytes > 0 {
                        unpacked[frameBytes - 1] &= UInt8((1 << remBits) - 1)
                    }
                    out = unpacked
                }
            } else {
                let frameBytes: Int
                if let explicit = nativeFrameByteCount {
                    frameBytes = explicit
                } else {
                    guard rows > 0, cols > 0, spp > 0, bitsAlloc >= 8, bitsAlloc % 8 == 0 else {
                        throw DICOMError.parsingFailed("StreamingDICOMFrameReader: missing or invalid image dimensions for native frame read")
                    }
                    let (pixels, ov1) = rows.multipliedReportingOverflow(by: cols)
                    let (samples, ov2) = pixels.multipliedReportingOverflow(by: spp)
                    let (bytes, ov3) = samples.multipliedReportingOverflow(by: bitsAlloc / 8)
                    guard !ov1, !ov2, !ov3 else {
                        throw DICOMError.limitExceeded("StreamingDICOMFrameReader: native frame byte size overflow")
                    }
                    frameBytes = bytes
                }
                guard frameBytes > 0, frameBytes <= maximumBytes else {
                    throw DICOMError.limitExceeded("StreamingDICOMFrameReader: native frame (\(frameBytes) B) exceeds cap \(maximumBytes) B")
                }
                let (relOff, offOverflow) = Int64(frameIndex).multipliedReportingOverflow(by: Int64(frameBytes))
                let (frameOffset, addOverflow) = dataOffset.addingReportingOverflow(relOff)
                let (frameEnd, endOverflow) = frameOffset.addingReportingOverflow(Int64(frameBytes))
                guard !offOverflow, !addOverflow, !endOverflow, frameOffset >= dataOffset, frameEnd <= pixelEnd else {
                    throw DICOMError.parsingFailed("StreamingDICOMFrameReader: native frame \(frameIndex) exceeds pixel data length")
                }
                out = try Self.preadExact(fd: fd, offset: frameOffset, count: frameBytes)
            }

        case let .encapsulated(botPayloadOffset, botByteLength, firstFragmentOffset, pixelDataEndOffset):
            out = try readEncapsulatedFrame(
                frameIndex: frameIndex,
                botPayloadOffset: botPayloadOffset,
                botByteLength: botByteLength,
                firstFragmentOffset: firstFragmentOffset,
                pixelDataEndOffset: pixelDataEndOffset,
                maximumBytes: maximumBytes,
                cancellation: cancellation
            )
        }

        try verifyIdentity()
        return out
    }

    private func verifyIdentity() throws {
        let current = try Self.statIdentity(fd: fd)
        guard current == fileIdentity else {
            throw DICOMError.parsingFailed("StreamingDICOMFrameReader: backing file mutated on disk during streaming read")
        }
    }

    private func readEncapsulatedFrame(
        frameIndex: Int,
        botPayloadOffset: Int64,
        botByteLength: Int64,
        firstFragmentOffset: Int64,
        pixelDataEndOffset: Int64,
        maximumBytes: Int,
        cancellation: DICOMCancellation
    ) throws -> Data {
        // PS3.5 Section A.4: Extended Offset Table Lengths (7FE0,0002) shall not appear without (7FE0,0001).
        if eotOffsetsData == nil && eotLengthsData != nil {
            throw DICOMError.parsingFailed("StreamingDICOMFrameReader: orphan Extended Offset Table Lengths (7FE0,0002) without (7FE0,0001)")
        }

        // 1. Extended Offset Table (7FE0,0001) + optional Lengths (7FE0,0002): O(1) seek
        if let eot = eotOffsetsData {
            // PS3.5 Section A.4: Extended Offset Table is only valid when the Basic Offset Table is empty.
            guard botByteLength == 0 else {
                throw DICOMError.parsingFailed("StreamingDICOMFrameReader: Extended Offset Table present alongside non-empty Basic Offset Table")
            }
            let (expectedEOTBytes, eotMulOverflow) = numberOfFrames.multipliedReportingOverflow(by: 8)
            guard !eotMulOverflow, eot.count == expectedEOTBytes else {
                throw DICOMError.parsingFailed("StreamingDICOMFrameReader: malformed Extended Offset Table byte length (\(eot.count))")
            }
            if let lenData = eotLengthsData {
                guard lenData.count == expectedEOTBytes else {
                    throw DICOMError.parsingFailed("StreamingDICOMFrameReader: malformed Extended Offset Table Lengths byte length (\(lenData.count))")
                }
            }
            guard let startRel = Int64(exactly: Self.readUInt64LE(eot, at: frameIndex * 8)) else {
                throw DICOMError.parsingFailed("StreamingDICOMFrameReader: EOT start offset overflow")
            }
            let (startPos, startOverflow) = firstFragmentOffset.addingReportingOverflow(startRel)
            guard !startOverflow, startPos >= firstFragmentOffset, startPos < pixelDataEndOffset else {
                throw DICOMError.parsingFailed("StreamingDICOMFrameReader: EOT start offset out of bounds")
            }
            let stopPos: Int64
            let requireExactEnd: Bool
            if frameIndex + 1 < numberOfFrames {
                guard let nextRel = Int64(exactly: Self.readUInt64LE(eot, at: (frameIndex + 1) * 8)) else {
                    throw DICOMError.parsingFailed("StreamingDICOMFrameReader: EOT end offset overflow")
                }
                let (nextPos, nextOverflow) = firstFragmentOffset.addingReportingOverflow(nextRel)
                guard !nextOverflow, nextPos > startPos, nextPos <= pixelDataEndOffset else {
                    throw DICOMError.parsingFailed("StreamingDICOMFrameReader: EOT offsets are non-monotonic or out of bounds")
                }
                stopPos = nextPos
                requireExactEnd = true
            } else {
                stopPos = pixelDataEndOffset
                requireExactEnd = false
            }
            var assembled = try collectFragments(
                from: startPos,
                stopBefore: stopPos,
                firstFragmentOffset: firstFragmentOffset,
                pixelDataEndOffset: pixelDataEndOffset,
                requireExactEnd: requireExactEnd,
                maximumBytes: maximumBytes,
                cancellation: cancellation
            )
            if let lenData = eotLengthsData {
                guard let declared = Int(exactly: Self.readUInt64LE(lenData, at: frameIndex * 8)), declared > 0 else {
                    throw DICOMError.parsingFailed("StreamingDICOMFrameReader: invalid EOT frame length")
                }
                if declared == assembled.count {
                    // exact match
                } else if assembled.count > declared && (assembled.count - declared == 1) && (declared % 2 == 1) && assembled.last == 0x00 {
                    assembled.removeLast()
                } else {
                    throw DICOMError.parsingFailed("StreamingDICOMFrameReader: EOT frame length mismatch")
                }
            }
            return assembled
        }

        // 2. Populated Basic Offset Table: O(1) 4-byte pread seek
        if botByteLength > 0 {
            let (expectedBOTBytes, botMulOverflow) = Int64(numberOfFrames).multipliedReportingOverflow(by: 4)
            guard !botMulOverflow, botByteLength == expectedBOTBytes else {
                throw DICOMError.parsingFailed("StreamingDICOMFrameReader: Basic Offset Table byte length (\(botByteLength)) does not match numberOfFrames (\(numberOfFrames))")
            }
            let botEntry = try Self.preadExact(fd: fd, offset: botPayloadOffset + Int64(frameIndex) * 4, count: 4)
            let startRel = Int64(Self.readUInt32LE(botEntry, at: 0))
            let (startPos, startOverflow) = firstFragmentOffset.addingReportingOverflow(startRel)
            guard !startOverflow, startPos >= firstFragmentOffset, startPos < pixelDataEndOffset else {
                throw DICOMError.parsingFailed("StreamingDICOMFrameReader: BOT start offset out of bounds")
            }
            let stopPos: Int64
            let requireExactEnd: Bool
            if frameIndex + 1 < numberOfFrames {
                let nextEntry = try Self.preadExact(fd: fd, offset: botPayloadOffset + Int64(frameIndex + 1) * 4, count: 4)
                let (nextPos, nextOverflow) = firstFragmentOffset.addingReportingOverflow(Int64(Self.readUInt32LE(nextEntry, at: 0)))
                guard !nextOverflow, nextPos > startPos, nextPos <= pixelDataEndOffset else {
                    throw DICOMError.parsingFailed("StreamingDICOMFrameReader: BOT offsets are non-monotonic or out of bounds")
                }
                stopPos = nextPos
                requireExactEnd = true
            } else {
                stopPos = pixelDataEndOffset
                requireExactEnd = false
            }
            return try collectFragments(
                from: startPos,
                stopBefore: stopPos,
                firstFragmentOffset: firstFragmentOffset,
                pixelDataEndOffset: pixelDataEndOffset,
                requireExactEnd: requireExactEnd,
                maximumBytes: maximumBytes,
                cancellation: cancellation
            )
        }

        // 3. Empty BOT fallback: lazily index fragment spans once, then O(1) pread per frame
        let indexedRanges: [[Range<Int64>]] = try cachedFrameFragmentRanges.withLock { cached in
            if let existing = cached { return existing }
            var allFragments: [Range<Int64>] = []
            var cursor = firstFragmentOffset
            while cursor + 8 <= pixelDataEndOffset {
                if let failure = cancellation.failure { throw failure }
                let hdr = try Self.preadExact(fd: fd, offset: cursor, count: 8)
                let g = Self.readUInt16LE(hdr, at: 0)
                let e = Self.readUInt16LE(hdr, at: 2)
                let len = Int64(Self.readUInt32LE(hdr, at: 4))
                if g == 0xFFFE && e == 0xE0DD { break }
                guard g == 0xFFFE && e == 0xE000 else {
                    throw DICOMError.parsingFailed("StreamingDICOMFrameReader: malformed encapsulated fragment tag")
                }
                let payloadStart = cursor + 8
                let payloadEnd = payloadStart + len
                guard payloadEnd <= pixelDataEndOffset else {
                    throw DICOMError.parsingFailed("StreamingDICOMFrameReader: encapsulated fragment extends past EOF")
                }
                allFragments.append(payloadStart..<payloadEnd)
                cursor = payloadEnd
            }
            let grouped: [[Range<Int64>]]
            if numberOfFrames == 1 {
                grouped = [allFragments]
            } else if allFragments.count == numberOfFrames {
                grouped = allFragments.map { [$0] }
            } else {
                throw DICOMError.parsingFailed("StreamingDICOMFrameReader: empty BOT fragment count (\(allFragments.count)) does not match numberOfFrames (\(numberOfFrames))")
            }
            cached = grouped
            return grouped
        }

        guard frameIndex < indexedRanges.count else {
            throw DICOMError.parsingFailed("StreamingDICOMFrameReader: frame \(frameIndex) missing from fragment index")
        }
        var output = Data()
        for range in indexedRanges[frameIndex] {
            guard let count = Int(exactly: range.upperBound - range.lowerBound),
                  count >= 0,
                  count <= maximumBytes - output.count else {
                throw DICOMError.limitExceeded("StreamingDICOMFrameReader: frame exceeds \(maximumBytes)-byte limit")
            }
            output.append(try Self.preadExact(fd: fd, offset: range.lowerBound, count: count))
        }
        return output
    }

    private func collectFragments(
        from startOffset: Int64,
        stopBefore endOffset: Int64,
        firstFragmentOffset: Int64,
        pixelDataEndOffset: Int64,
        requireExactEnd: Bool,
        maximumBytes: Int,
        cancellation: DICOMCancellation
    ) throws -> Data {
        guard startOffset >= firstFragmentOffset,
              startOffset < endOffset,
              endOffset <= pixelDataEndOffset,
              endOffset <= fileIdentity.size else {
            throw DICOMError.parsingFailed("StreamingDICOMFrameReader: encapsulated frame range out of bounds")
        }
        var cursor = startOffset
        var out = Data()
        var fragmentCount = 0
        while cursor + 8 <= endOffset {
            if let failure = cancellation.failure { throw failure }
            let hdr = try Self.preadExact(fd: fd, offset: cursor, count: 8)
            let g = Self.readUInt16LE(hdr, at: 0)
            let e = Self.readUInt16LE(hdr, at: 2)
            let len = Int64(Self.readUInt32LE(hdr, at: 4))
            if g == 0xFFFE && e == 0xE0DD { break }
            guard g == 0xFFFE && e == 0xE000 else {
                throw DICOMError.parsingFailed("StreamingDICOMFrameReader: unexpected tag inside encapsulated frame")
            }
            let (payloadStart, psOverflow) = cursor.addingReportingOverflow(8)
            let (payloadEnd, peOverflow) = payloadStart.addingReportingOverflow(len)
            guard !psOverflow, !peOverflow, payloadEnd <= endOffset else {
                throw DICOMError.parsingFailed("StreamingDICOMFrameReader: fragment extends past frame boundary")
            }
            guard let count = Int(exactly: len), count >= 0, count <= maximumBytes - out.count else {
                throw DICOMError.limitExceeded("StreamingDICOMFrameReader: encapsulated frame exceeds \(maximumBytes)-byte limit")
            }
            out.append(try Self.preadExact(fd: fd, offset: payloadStart, count: count))
            fragmentCount += 1
            cursor = payloadEnd
        }
        guard fragmentCount > 0 else {
            throw DICOMError.parsingFailed("StreamingDICOMFrameReader: no fragments found for encapsulated frame")
        }
        if requireExactEnd && cursor != endOffset {
            throw DICOMError.parsingFailed("StreamingDICOMFrameReader: encapsulated frame offset did not align on fragment boundary")
        }
        return out
    }

    // MARK: - Low-level pread & Part 10 Scanners

    private struct TopLevelScanResult {
        let pixelDataTagOffset: Int64
        let location: PixelLocation
    }

    private static func scanFileMeta(fd: Int32, fileSize: Int64) throws -> (datasetStart: Int64, transferSyntaxUID: String) {
        var pos: Int64 = 132
        var tsUID = TransferSyntax.explicitVRLittleEndian.uid
        while pos + 8 <= fileSize {
            let hdr = try preadExact(fd: fd, offset: pos, count: 8)
            let group = readUInt16LE(hdr, at: 0)
            let elem = readUInt16LE(hdr, at: 2)
            // Terminate strictly on the first non-Group-0002 element rather than trusting
            // FileMetaInformationGroupLength (0002,0000), which some encoders under-report.
            if group != 0x0002 { break }
            let vr0 = hdr[4], vr1 = hdr[5]
            let isLongVR = isExplicitLongVR(vr0, vr1)
            let headerLen: Int64
            let valueLen: Int64
            if isLongVR {
                guard pos + 12 <= fileSize else { throw DICOMError.parsingFailed("Truncated Group 0002 long VR header") }
                let lenBytes = try preadExact(fd: fd, offset: pos + 8, count: 4)
                headerLen = 12
                valueLen = Int64(readUInt32LE(lenBytes, at: 0))
            } else {
                headerLen = 8
                valueLen = Int64(readUInt16LE(hdr, at: 6))
            }
            let valueStart = pos + headerLen
            let valueEnd = valueStart + valueLen
            guard valueEnd <= fileSize else { throw DICOMError.parsingFailed("Group 0002 element exceeds EOF") }
            if elem == 0x0010, valueLen > 0, valueLen <= 128 {
                let raw = try preadExact(fd: fd, offset: valueStart, count: Int(valueLen))
                if let s = String(data: raw, encoding: .ascii)?
                    .trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n\0")),
                   !s.isEmpty {
                    tsUID = s
                }
            }
            pos = valueEnd
        }
        return (pos, tsUID)
    }

    private static func scanTopLevelUntilPixelData(
        fd: Int32,
        datasetStart: Int64,
        fileSize: Int64,
        maximumHeaderBytes: Int,
        isExplicitVR: Bool,
        isBigEndian: Bool
    ) throws -> TopLevelScanResult {
        var pos = datasetStart
        let headerCap = Int64(maximumHeaderBytes)
        while pos + 8 <= fileSize {
            guard pos <= headerCap else {
                throw DICOMError.limitExceeded("StreamingDICOMFrameReader: header prefix before (7FE0,0010) exceeds \(maximumHeaderBytes) bytes")
            }
            let hdr = try preadExact(fd: fd, offset: pos, count: 8)
            let group = readUInt16(hdr, at: 0, bigEndian: isBigEndian)
            let elem = readUInt16(hdr, at: 2, bigEndian: isBigEndian)
            let headerLen: Int64
            let valueLen: UInt32
            let isSequenceVR: Bool

            if isExplicitVR {
                let vr0 = hdr[4], vr1 = hdr[5]
                isSequenceVR = (vr0 == 0x53 && vr1 == 0x51) // "SQ"
                if isExplicitLongVR(vr0, vr1) {
                    guard pos + 12 <= fileSize else { throw DICOMError.parsingFailed("Truncated explicit VR header") }
                    let lbytes = try preadExact(fd: fd, offset: pos + 8, count: 4)
                    headerLen = 12
                    valueLen = readUInt32(lbytes, at: 0, bigEndian: isBigEndian)
                } else {
                    headerLen = 8
                    valueLen = UInt32(readUInt16(hdr, at: 6, bigEndian: isBigEndian))
                }
            } else {
                headerLen = 8
                valueLen = readUInt32(hdr, at: 4, bigEndian: isBigEndian)
                isSequenceVR = (valueLen == 0xFFFFFFFF && !(group == 0x7FE0 && elem == 0x0010))
            }

            if group == 0x7FE0 && elem == 0x0010 {
                let valueStart = pos + headerLen
                if valueLen == 0xFFFFFFFF {
                    // Encapsulated pixel data: read BOT item header
                    guard valueStart + 8 <= fileSize else {
                        throw DICOMError.parsingFailed("StreamingDICOMFrameReader: truncated BOT header")
                    }
                    let botHdr = try preadExact(fd: fd, offset: valueStart, count: 8)
                    guard readUInt16LE(botHdr, at: 0) == 0xFFFE,
                          readUInt16LE(botHdr, at: 2) == 0xE000 else {
                        throw DICOMError.parsingFailed("StreamingDICOMFrameReader: missing Basic Offset Table item")
                    }
                    let botLen = Int64(readUInt32LE(botHdr, at: 4))
                    let botPayload = valueStart + 8
                    let firstFrag = botPayload + botLen
                    guard firstFrag <= fileSize else {
                        throw DICOMError.parsingFailed("StreamingDICOMFrameReader: BOT extends past EOF")
                    }
                    return TopLevelScanResult(
                        pixelDataTagOffset: pos,
                        location: .encapsulated(
                            botPayloadOffset: botPayload,
                            botByteLength: botLen,
                            firstFragmentOffset: firstFrag,
                            pixelDataEndOffset: fileSize
                        )
                    )
                } else {
                    let byteLen = Int64(valueLen)
                    guard valueStart + byteLen <= fileSize else {
                        throw DICOMError.parsingFailed("StreamingDICOMFrameReader: native pixel data extends past EOF")
                    }
                    return TopLevelScanResult(
                        pixelDataTagOffset: pos,
                        location: .native(dataOffset: valueStart, byteLength: byteLen, isBigEndian: isBigEndian)
                    )
                }
            }

            if valueLen == 0xFFFFFFFF {
                // Skip undefined-length sequence (including CP-246 private UN sequence)
                let implicitChildren = !isExplicitVR || !isSequenceVR
                pos = try skipUndefinedLengthSequence(
                    fd: fd,
                    startOffset: pos + headerLen,
                    fileSize: fileSize,
                    isExplicitVR: !implicitChildren,
                    isBigEndian: implicitChildren ? false : isBigEndian,
                    depth: 0
                )
            } else {
                pos += headerLen + Int64(valueLen)
            }
        }
        throw DICOMError.parsingFailed("StreamingDICOMFrameReader: Pixel Data (7FE0,0010) not found")
    }

    private static func skipUndefinedLengthSequence(
        fd: Int32,
        startOffset: Int64,
        fileSize: Int64,
        isExplicitVR: Bool,
        isBigEndian: Bool,
        depth: Int
    ) throws -> Int64 {
        guard depth < 64 else {
            throw DICOMError.limitExceeded("StreamingDICOMFrameReader: sequence nesting depth exceeded 64")
        }
        var pos = startOffset
        while pos + 8 <= fileSize {
            let hdr = try preadExact(fd: fd, offset: pos, count: 8)
            let g = readUInt16(hdr, at: 0, bigEndian: isBigEndian)
            let e = readUInt16(hdr, at: 2, bigEndian: isBigEndian)
            let l = readUInt32(hdr, at: 4, bigEndian: isBigEndian)
            if g == 0xFFFE && e == 0xE0DD {
                return pos + 8
            }
            guard g == 0xFFFE && e == 0xE000 else {
                throw DICOMError.parsingFailed("StreamingDICOMFrameReader: malformed item inside undefined-length sequence")
            }
            pos += 8
            if l == 0xFFFFFFFF {
                pos = try skipUndefinedLengthItem(
                    fd: fd,
                    startOffset: pos,
                    fileSize: fileSize,
                    isExplicitVR: isExplicitVR,
                    isBigEndian: isBigEndian,
                    depth: depth + 1
                )
            } else {
                pos += Int64(l)
            }
        }
        throw DICOMError.parsingFailed("StreamingDICOMFrameReader: unterminated undefined-length sequence")
    }

    private static func skipUndefinedLengthItem(
        fd: Int32,
        startOffset: Int64,
        fileSize: Int64,
        isExplicitVR: Bool,
        isBigEndian: Bool,
        depth: Int
    ) throws -> Int64 {
        var pos = startOffset
        while pos + 8 <= fileSize {
            let hdr = try preadExact(fd: fd, offset: pos, count: 8)
            let g = readUInt16(hdr, at: 0, bigEndian: isBigEndian)
            let e = readUInt16(hdr, at: 2, bigEndian: isBigEndian)
            if g == 0xFFFE && e == 0xE00D {
                return pos + 8
            }
            let headerLen: Int64
            let valueLen: UInt32
            let isSQ: Bool
            if isExplicitVR {
                let vr0 = hdr[4], vr1 = hdr[5]
                isSQ = (vr0 == 0x53 && vr1 == 0x51)
                if isExplicitLongVR(vr0, vr1) {
                    let lbytes = try preadExact(fd: fd, offset: pos + 8, count: 4)
                    headerLen = 12
                    valueLen = readUInt32(lbytes, at: 0, bigEndian: isBigEndian)
                } else {
                    headerLen = 8
                    valueLen = UInt32(readUInt16(hdr, at: 6, bigEndian: isBigEndian))
                }
            } else {
                headerLen = 8
                valueLen = readUInt32(hdr, at: 4, bigEndian: isBigEndian)
                isSQ = false
            }
            if valueLen == 0xFFFFFFFF {
                let implicitChildren = !isExplicitVR || !isSQ
                pos = try skipUndefinedLengthSequence(
                    fd: fd,
                    startOffset: pos + headerLen,
                    fileSize: fileSize,
                    isExplicitVR: !implicitChildren,
                    isBigEndian: implicitChildren ? false : isBigEndian,
                    depth: depth + 1
                )
            } else {
                pos += headerLen + Int64(valueLen)
            }
        }
        throw DICOMError.parsingFailed("StreamingDICOMFrameReader: unterminated undefined-length item")
    }

    private static func isExplicitLongVR(_ b0: UInt8, _ b1: UInt8) -> Bool {
        switch (b0, b1) {
        case (0x4F, 0x42), (0x4F, 0x44), (0x4F, 0x46), (0x4F, 0x4C), (0x4F, 0x56), (0x4F, 0x57), // OB OD OF OL OV OW
             (0x53, 0x51), (0x53, 0x56), // SQ SV
             (0x55, 0x43), (0x55, 0x4E), (0x55, 0x52), (0x55, 0x54), (0x55, 0x56): // UC UN UR UT UV
            return true
        default:
            return false
        }
    }

    private static func statIdentity(fd: Int32) throws -> FileIdentity {
        var st = stat()
        guard fstat(fd, &st) == 0 else {
            throw DICOMError.parsingFailed("StreamingDICOMFrameReader: fstat failed (errno \(errno))")
        }
        #if canImport(Darwin)
        let mSec = Int64(st.st_mtimespec.tv_sec)
        let mNsec = Int64(st.st_mtimespec.tv_nsec)
        #else
        let mSec = Int64(st.st_mtim.tv_sec)
        let mNsec = Int64(st.st_mtim.tv_nsec)
        #endif
        return FileIdentity(
            device: UInt64(bitPattern: Int64(st.st_dev)),
            inode: UInt64(st.st_ino),
            size: Int64(st.st_size),
            mtimeSec: mSec,
            mtimeNsec: mNsec
        )
    }

    private static func preadExact(fd: Int32, offset: Int64, count: Int) throws -> Data {
        guard count >= 0 else { throw DICOMError.parsingFailed("Negative pread count") }
        if count == 0 { return Data() }
        var data = Data(count: count)
        var totalRead = 0
        try data.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            while totalRead < count {
                let n = pread(fd, base.advanced(by: totalRead), count - totalRead, off_t(offset + Int64(totalRead)))
                if n > 0 {
                    totalRead += n
                } else if n < 0 && errno == EINTR {
                    continue
                } else {
                    throw DICOMError.parsingFailed("StreamingDICOMFrameReader: short pread at offset \(offset) (read \(totalRead)/\(count))")
                }
            }
        }
        return data
    }

    private static func readUInt16LE(_ data: Data, at i: Int) -> UInt16 {
        UInt16(data[i]) | (UInt16(data[i + 1]) << 8)
    }

    private static func readUInt16(_ data: Data, at i: Int, bigEndian: Bool) -> UInt16 {
        bigEndian
            ? ((UInt16(data[i]) << 8) | UInt16(data[i + 1]))
            : (UInt16(data[i]) | (UInt16(data[i + 1]) << 8))
    }

    private static func readUInt32LE(_ data: Data, at i: Int) -> UInt32 {
        UInt32(data[i])
            | (UInt32(data[i + 1]) << 8)
            | (UInt32(data[i + 2]) << 16)
            | (UInt32(data[i + 3]) << 24)
    }

    private static func readUInt32(_ data: Data, at i: Int, bigEndian: Bool) -> UInt32 {
        if bigEndian {
            return (UInt32(data[i]) << 24)
                | (UInt32(data[i + 1]) << 16)
                | (UInt32(data[i + 2]) << 8)
                | UInt32(data[i + 3])
        }
        return readUInt32LE(data, at: i)
    }

    private static func readUInt64LE(_ data: Data, at i: Int) -> UInt64 {
        let lo = UInt64(readUInt32LE(data, at: i))
        let hi = UInt64(readUInt32LE(data, at: i + 4))
        return lo | (hi << 32)
    }
}
#endif
