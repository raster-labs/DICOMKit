import Foundation

/// Caller-selected resource bounds for a single compressed frame, enforced before sample decoding.
/// These are application resource policies, not DICOM size limits.
public struct PixelDecodeLimits: Sendable {
    /// Maximum compressed bytes in one codestream.
    public let maximumEncodedBytes: Int
    /// Maximum unpacked output bytes in one frame.
    public let maximumDecodedBytes: Int
    /// Maximum pixels in one frame (bounds decoder intermediate planes as well).
    public let maximumPixels: Int
    /// Default per-frame limits: 64 MiB encoded, 256 MiB decoded output, and 64 million pixels.
    public static var `default`: PixelDecodeLimits { PixelDecodeLimits() }

    /// Creates per-frame resource bounds. Nonpositive limits refuse every frame.
    public init(maximumEncodedBytes: Int = 64 << 20, maximumDecodedBytes: Int = 256 << 20,
                maximumPixels: Int = 64 << 20) {
        self.maximumEncodedBytes = maximumEncodedBytes
        self.maximumDecodedBytes = maximumDecodedBytes
        self.maximumPixels = maximumPixels
    }

    func validate(_ data: Data, descriptor d: PixelDataDescriptor, frameIndex: Int,
                  allowOneBit: Bool = false, allow32Bit: Bool = false) throws -> Int {
        try validate(encodedByteCount: data.count, descriptor: d, frameIndex: frameIndex,
                     allowOneBit: allowOneBit, allow32Bit: allow32Bit)
    }

    func validate(encodedByteCount: Int, descriptor d: PixelDataDescriptor, frameIndex: Int,
                  allowOneBit: Bool = false, allow32Bit: Bool = false) throws -> Int {
        do {
            return try validateManaged(encodedByteCount: encodedByteCount, descriptor: d, frameIndex: frameIndex,
                                       allowOneBit: allowOneBit, allow32Bit: allow32Bit)
        } catch {
            switch error.operand1 {
            case 0: throw DICOMError.limitExceeded("Compressed frame exceeds encoded byte budget or is empty")
            case 1: throw DICOMError.parsingFailed("Invalid compressed frame descriptor or frame index")
            default: throw DICOMError.limitExceeded("Compressed frame exceeds decoded pixel/byte budget")
            }
        }
    }

    /// Validate per-frame resource bounds before sample decoding, throwing `DICOMManagedFailure` on refusal.
    public func validateManaged(encodedByteCount: Int, descriptor d: PixelDataDescriptor,
                         frameIndex: Int, allowOneBit: Bool = false, allow32Bit: Bool = false) throws(DICOMManagedFailure) -> Int {
        try validateManagedOutcome(encodedByteCount: encodedByteCount, descriptor: d, frameIndex: frameIndex,
                                   allowOneBit: allowOneBit, allow32Bit: allow32Bit).get()
    }

    /// Validate per-frame resource bounds before sample decoding using a scalar outcome.
    public func validateManagedOutcome(encodedByteCount: Int, descriptor d: PixelDataDescriptor,
                         frameIndex: Int, allowOneBit: Bool = false, allow32Bit: Bool = false) -> DICOMManagedOutcome<Int> {
        guard encodedByteCount > 0, encodedByteCount <= maximumEncodedBytes else {
            return .failure(DICOMManagedFailure(.limitExceeded, 0, encodedByteCount))
        }
        guard frameIndex >= 0, frameIndex < d.numberOfFrames,
              d.rows > 0, d.columns > 0,
              d.planarConfiguration == 0 || d.planarConfiguration == 1 else {
            return .failure(DICOMManagedFailure(.invalidDescriptor, 1, frameIndex))
        }

        let (pixels, pixelOverflow) = d.rows.multipliedReportingOverflow(by: d.columns)
        guard !pixelOverflow, pixels > 0, pixels <= maximumPixels else {
            return .failure(DICOMManagedFailure(.limitExceeded, 2))
        }

        if allowOneBit && d.bitsAllocated == 1 {
            guard d.samplesPerPixel == 1, d.bitsStored == 1, d.highBit == 0, !d.isSigned else {
                return .failure(DICOMManagedFailure(.invalidDescriptor, 1, frameIndex))
            }
            let bytes = (pixels - 1) / 8 + 1
            guard bytes > 0, bytes <= maximumDecodedBytes else {
                return .failure(DICOMManagedFailure(.limitExceeded, 2))
            }
            return .success(bytes)
        }

        let validBitsAllocated = d.bitsAllocated == 8 || d.bitsAllocated == 16 || (allow32Bit && d.bitsAllocated == 32)
        guard d.samplesPerPixel == 1 || d.samplesPerPixel == 3,
              validBitsAllocated,
              (2...d.bitsAllocated).contains(d.bitsStored), d.highBit == d.bitsStored - 1 else {
            return .failure(DICOMManagedFailure(.invalidDescriptor, 1, frameIndex))
        }
        let (samples, sampleOverflow) = pixels.multipliedReportingOverflow(by: d.samplesPerPixel)
        let (bytes, byteOverflow) = samples.multipliedReportingOverflow(by: d.bitsAllocated / 8)
        guard !sampleOverflow, !byteOverflow,
              bytes > 0, bytes <= maximumDecodedBytes else {
            return .failure(DICOMManagedFailure(.limitExceeded, 2))
        }
        return .success(bytes)
    }
}

/// A source inconsistency encountered during an explicitly enabled decoding recovery.
public enum PixelDecodeDiagnostic: Sendable, Equatable {
    /// The JPEG-LS stream has a wider precision than the source Bits Stored attribute.
    case sourcePrecisionMismatch(sourceBitsStored: Int, encodedPrecision: Int)
    /// The 13...16-bit lossless JPEG-LS stream omitted an LSE preset segment and was
    /// decoded using legacy unclamped ITU-T T.87 Table C.2 thresholds.
    case legacyUnclampedPresetRecovered(encodedPrecision: Int)
}

/// Decoded bytes and their actual color/layout, retaining the requested source frame identity.
/// The original DICOM descriptor remains available to the caller as source provenance.
public struct DecodedPixelFrame: Sendable {
    /// Uncompressed samples, little endian for multibyte samples.
    public let data: Data
    /// Describes the decoded bytes, including any codec color conversion.
    public let descriptor: PixelDataDescriptor
    /// Zero-based index of the frame in the source object.
    public let sourceFrameIndex: Int

    /// Explicit recovery diagnostics; source metadata is never rewritten by the decoder.
    public let diagnostics: [PixelDecodeDiagnostic]

    /// Creates a decoded result.
    public init(data: Data, descriptor: PixelDataDescriptor, sourceFrameIndex: Int,
                diagnostics: [PixelDecodeDiagnostic] = []) {
        self.data = data
        self.descriptor = descriptor
        self.sourceFrameIndex = sourceFrameIndex
        self.diagnostics = diagnostics
    }
}
