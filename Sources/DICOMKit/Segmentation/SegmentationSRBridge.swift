//
// SegmentationSRBridge.swift
// DICOMKit
//
// Spatial and semantic bridge between DICOM Segmentation (PS3.3 A.51 / C.8.20)
// and DICOM Structured Reporting (PS3.16 TID 1500 / TID 1501 / TID 1410 / TID 1411).
//
// Associates 2D/3D measurements and ROIs with DICOM Segmentation segments by testing
// pixel/mask intersection and transferring Segment metadata (Tracking ID, Tracking UID,
// Segmented Property Category/Type/Modifier, Anatomic Region/Modifier, and Segment Number)
// into anatomical SR measurements.
//

import Foundation
import DICOMCore

/// Resolved anatomical and tracking context derived from a DICOM `Segmentation` `Segment`.
public struct SegmentAnatomicalContext: Sendable, Equatable, Hashable {
    /// 1-based Segment Number `(0062,0004)` (or labelmap value).
    public let segmentNumber: Int
    /// Human-readable `Segment Label (0062,0005)`.
    public let segmentLabel: String
    /// `Tracking ID (0062,0020)` if present, otherwise `segmentLabel`.
    public let trackingIdentifier: String
    /// `Tracking UID (0062,0021)` if present.
    public let trackingUID: String?
    /// Coded clinical finding (`Finding (121071, DCM)`), e.g., `(52988006, SCT, "Lesion")` or `(4147007, SCT, "Mass")`.
    public let finding: CodedConcept?
    /// Coded anatomical structure (`Finding Site (363698007, SCT)`), e.g., `(64033007, SCT, "Kidney")` or `(10200004, SCT, "Liver")`.
    public let findingSite: CodedConcept?
    /// Coded laterality (`Laterality (272741003, SCT)`), e.g., `(7771000, SCT, "Left")` or `(24028007, SCT, "Right")`.
    public let laterality: CodedConcept?
    /// SOP Class UID of the `Segmentation` object.
    public let segmentationSOPClassUID: String
    /// SOP Instance UID of the `Segmentation` object.
    public let segmentationSOPInstanceUID: String
    /// 1-based frame number of the `Segmentation` object where the match occurred, if applicable.
    public let matchedSegmentationFrameNumber: Int?
    /// Fraction (`0.0...1.0`) of sampled measurement points that fell inside this segment's mask.
    public let overlapFraction: Double

    public init(
        segmentNumber: Int,
        segmentLabel: String,
        trackingIdentifier: String,
        trackingUID: String? = nil,
        finding: CodedConcept? = nil,
        findingSite: CodedConcept? = nil,
        laterality: CodedConcept? = nil,
        segmentationSOPClassUID: String,
        segmentationSOPInstanceUID: String,
        matchedSegmentationFrameNumber: Int? = nil,
        overlapFraction: Double = 1.0
    ) {
        self.segmentNumber = segmentNumber
        self.segmentLabel = segmentLabel
        self.trackingIdentifier = trackingIdentifier
        self.trackingUID = trackingUID
        self.finding = finding
        self.findingSite = findingSite
        self.laterality = laterality
        self.segmentationSOPClassUID = segmentationSOPClassUID
        self.segmentationSOPInstanceUID = segmentationSOPInstanceUID
        self.matchedSegmentationFrameNumber = matchedSegmentationFrameNumber
        self.overlapFraction = overlapFraction
    }
}

/// Bridge that associates spatial measurements and annotations with DICOM `Segmentation` segments
/// and extracts coded anatomical context for TID 1500 / TID 1501 / TID 1410 / TID 1411 Structured Reports.
public enum SegmentationSRBridge: Sendable {

    /// Resolves the coded anatomical and finding context of a `Segment` within a `Segmentation`.
    public static func anatomicalContext(
        for segment: Segment,
        in segmentation: Segmentation,
        matchedFrameNumber: Int? = nil,
        overlapFraction: Double = 1.0
    ) -> SegmentAnatomicalContext {
        let parsedFromLabel = DICOMAnnotationLabelParser.parse(segment.segmentLabel)
        let trackingID = (segment.trackingID?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? parsedFromLabel.trackingIdentifier
            ?? segment.segmentLabel

        // Check whether the segment represents a Morphologically Altered Structure (49755003, SCT)
        // or a known lesion/mass/nodule/cyst finding type
        let isMorphologicalFinding: Bool = {
            if segment.category?.codeValue == "49755003" {
                return true
            }
            if let typeCode = segment.type?.codeValue,
               SRClinicalCatalog.findingTypes.contains(where: { $0.concept.codeValue == typeCode }) {
                return true
            }
            return false
        }()

        var finding: CodedConcept? = nil
        var findingSite: CodedConcept? = nil
        var laterality: CodedConcept? = nil

        if isMorphologicalFinding {
            finding = segment.type ?? parsedFromLabel.finding
            if let region = segment.anatomicRegion {
                let decomposed = SRClinicalCatalog.decomposeAnatomicConcept(
                    region,
                    modifier: segment.anatomicRegionModifier ?? segment.typeModifier
                )
                findingSite = decomposed.findingSite
                laterality = decomposed.laterality
            } else {
                findingSite = parsedFromLabel.findingSite
                laterality = segment.anatomicRegionModifier ?? segment.typeModifier ?? parsedFromLabel.laterality
            }
        } else {
            let rawSite = segment.anatomicRegion ?? segment.type ?? parsedFromLabel.findingSite
            let rawMod = segment.typeModifier ?? segment.anatomicRegionModifier ?? parsedFromLabel.laterality
            if let site = rawSite {
                let decomposed = SRClinicalCatalog.decomposeAnatomicConcept(site, modifier: rawMod)
                findingSite = decomposed.findingSite
                laterality = decomposed.laterality ?? rawMod
            } else {
                laterality = rawMod
            }
            finding = parsedFromLabel.finding
        }

        return SegmentAnatomicalContext(
            segmentNumber: segment.segmentNumber,
            segmentLabel: segment.segmentLabel,
            trackingIdentifier: trackingID,
            trackingUID: segment.trackingUID,
            finding: finding,
            findingSite: findingSite,
            laterality: laterality,
            segmentationSOPClassUID: segmentation.sopClassUID,
            segmentationSOPInstanceUID: segmentation.sopInstanceUID,
            matchedSegmentationFrameNumber: matchedFrameNumber,
            overlapFraction: overlapFraction
        )
    }

    /// Spatially matches a set of 2D measurement coordinates `(column, row)` in image pixel space
    /// against a DICOM `Segmentation` and its `pixelData`.
    ///
    /// For a 2-point ruler/line segment, interior points along the line are sampled together with
    /// the endpoints and midpoint so a diameter line drawn across a segmented organ or lesion
    /// reliably intersects the segment mask even when endpoints sit near the boundary.
    ///
    /// - Parameters:
    ///   - points: Measurement coordinates `(column, row)` in pixel space.
    ///   - sourceImageSOPInstanceUID: Optional SOP Instance UID of the measured source image (used to filter `DerivationImageSequence` when populated).
    ///   - sourceFrameNumber: Optional 1-based frame number of the measured source image.
    ///   - segmentation: Parsed DICOM `Segmentation` object.
    ///   - pixelData: Raw `Pixel Data (7FE0,0010)` of the `Segmentation`.
    ///   - fractionalThreshold: Minimum normalized value (`1...255`) considered inside a `.fractional` segment mask (default: `128`).
    /// - Returns: The `SegmentAnatomicalContext` of the segment with the highest positive overlap, or `nil` if no segment intersects the points.
    public static func matchSegment(
        forPoints points: [(column: Double, row: Double)],
        sourceImageSOPInstanceUID: String? = nil,
        sourceFrameNumber: Int? = nil,
        in segmentation: Segmentation,
        pixelData: Data,
        fractionalThreshold: UInt8 = 128
    ) -> SegmentAnatomicalContext? {
        guard !points.isEmpty, segmentation.rows > 0, segmentation.columns > 0 else {
            return nil
        }

        let samplePixels = sampleCoordinates(
            for: points,
            columns: segmentation.columns,
            rows: segmentation.rows
        )
        guard !samplePixels.isEmpty else { return nil }

        // Handle LABELMAP segmentation (each pixel value is the Segment Number)
        if segmentation.segmentationType == .labelmap {
            let candidateFrames = candidateFrameIndices(
                in: segmentation,
                sourceImageSOPInstanceUID: sourceImageSOPInstanceUID,
                sourceFrameNumber: sourceFrameNumber
            )
            var bestSegment: Segment? = nil
            var bestFrameNumber: Int? = nil
            var bestOverlap = 0.0

            let paddingValue = segmentation.pixelPaddingValue ?? 0
            let segmentByNumber = Dictionary(
                segmentation.segments.map { ($0.segmentNumber, $0) },
                uniquingKeysWith: { first, _ in first }
            )

            for frameIdx in candidateFrames {
                guard let labels = SegmentationPixelDataExtractor.extractLabelmapFrame(
                    from: pixelData,
                    frameIndex: frameIdx,
                    rows: segmentation.rows,
                    columns: segmentation.columns,
                    bitsAllocated: segmentation.bitsAllocated
                ) else { continue }

                var counts: [Int: Int] = [:]
                for px in samplePixels {
                    let idx = px.row * segmentation.columns + px.col
                    guard idx >= 0, idx < labels.count else { continue }
                    let segNum = Int(labels[idx])
                    if segNum == paddingValue && paddingValue == 0 {
                        continue
                    }
                    if segmentByNumber[segNum] != nil {
                        counts[segNum, default: 0] += 1
                    }
                }

                for (segNum, hits) in counts where hits > 0 {
                    let fraction = Double(hits) / Double(samplePixels.count)
                    if fraction > bestOverlap, let seg = segmentByNumber[segNum] {
                        bestOverlap = fraction
                        bestSegment = seg
                        bestFrameNumber = frameIdx + 1
                    }
                }
            }

            if let matched = bestSegment {
                return anatomicalContext(
                    for: matched,
                    in: segmentation,
                    matchedFrameNumber: bestFrameNumber,
                    overlapFraction: bestOverlap
                )
            }
            return nil
        }

        // Handle BINARY and FRACTIONAL segmentations
        let candidateFrames = candidateFrameIndices(
            in: segmentation,
            sourceImageSOPInstanceUID: sourceImageSOPInstanceUID,
            sourceFrameNumber: sourceFrameNumber
        )

        let segmentByNumber = Dictionary(
            segmentation.segments.map { ($0.segmentNumber, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var bestSegment: Segment? = nil
        var bestFrameNumber: Int? = nil
        var bestOverlap = 0.0

        for frameIdx in candidateFrames {
            let segNumber: Int
            if frameIdx < segmentation.perFrameFunctionalGroups.count,
               let refNum = segmentation.perFrameFunctionalGroups[frameIdx].segmentIdentification?.referencedSegmentNumber {
                segNumber = refNum
            } else if frameIdx < segmentation.segments.count {
                segNumber = segmentation.segments[frameIdx].segmentNumber
            } else {
                continue
            }

            guard let segment = segmentByNumber[segNumber] else { continue }

            let mask: [UInt8]?
            switch segmentation.segmentationType {
            case .binary:
                mask = SegmentationPixelDataExtractor.extractBinaryFrame(
                    from: pixelData,
                    frameIndex: frameIdx,
                    rows: segmentation.rows,
                    columns: segmentation.columns
                )
            case .fractional:
                let maxVal = segmentation.maxFractionalValue ?? 255
                mask = SegmentationPixelDataExtractor.extractFractionalFrame(
                    from: pixelData,
                    frameIndex: frameIdx,
                    rows: segmentation.rows,
                    columns: segmentation.columns,
                    bitsAllocated: segmentation.bitsAllocated,
                    maxValue: maxVal
                )
            case .labelmap:
                mask = nil
            }

            guard let unwrappedMask = mask else { continue }
            let threshold: UInt8 = segmentation.segmentationType == .binary ? 1 : max(1, fractionalThreshold)

            var hits = 0
            for px in samplePixels {
                let idx = px.row * segmentation.columns + px.col
                if idx >= 0, idx < unwrappedMask.count, unwrappedMask[idx] >= threshold {
                    hits += 1
                }
            }

            if hits > 0 {
                let fraction = Double(hits) / Double(samplePixels.count)
                if fraction > bestOverlap {
                    bestOverlap = fraction
                    bestSegment = segment
                    bestFrameNumber = frameIdx + 1
                }
            }
        }

        if let matched = bestSegment {
            return anatomicalContext(
                for: matched,
                in: segmentation,
                matchedFrameNumber: bestFrameNumber,
                overlapFraction: bestOverlap
            )
        }
        return nil
    }

    /// Enriches a `DICOMAnnotation` with anatomical context (`trackingIdentifier`, `trackingUID`,
    /// `finding`, `findingSite`, `laterality`, and `referencedSegmentNumber`) when its coordinates
    /// intersect a segment in `segmentation`.
    public static func enrichAnnotation(
        _ annotation: DICOMAnnotation,
        with segmentation: Segmentation,
        pixelData: Data,
        imageWidth: Int,
        imageHeight: Int
    ) -> DICOMAnnotation {
        let pixelPts = annotation.points.map {
            $0.toPixel(space: annotation.coordinateSpace, imageWidth: imageWidth, imageHeight: imageHeight)
        }
        guard let match = matchSegment(
            forPoints: pixelPts,
            sourceImageSOPInstanceUID: annotation.referencedSOPInstanceUID,
            sourceFrameNumber: annotation.referencedFrameNumbers?.first,
            in: segmentation,
            pixelData: pixelData
        ) else {
            return annotation
        }

        var copy = annotation
        if copy.trackingIdentifier == nil || copy.trackingIdentifier?.isEmpty == true {
            copy.trackingIdentifier = match.trackingIdentifier
        }
        if copy.trackingUID == nil || copy.trackingUID?.isEmpty == true {
            copy.trackingUID = match.trackingUID
        }
        if copy.finding == nil {
            copy.finding = match.finding
        }
        if copy.findingSite == nil {
            copy.findingSite = match.findingSite
        }
        if copy.laterality == nil {
            copy.laterality = match.laterality
        }
        if copy.referencedSegmentNumber == nil {
            copy.referencedSegmentNumber = match.segmentNumber
        }
        return copy
    }

    // MARK: - Private Sampling & Frame Filtering Helpers

    private static func candidateFrameIndices(
        in segmentation: Segmentation,
        sourceImageSOPInstanceUID: String?,
        sourceFrameNumber: Int?
    ) -> [Int] {
        let allFrames = Array(0..<max(0, segmentation.numberOfFrames))
        guard let sourceUID = sourceImageSOPInstanceUID, !sourceUID.isEmpty else {
            return allFrames
        }

        // Filter frames that explicitly cite `sourceUID` in their DerivationImageSequence
        var matchedFrames: [Int] = []
        var anyFrameHasDerivationSource = false

        for (idx, fg) in segmentation.perFrameFunctionalGroups.enumerated() where idx < segmentation.numberOfFrames {
            if let sources = fg.derivationImage?.sourceImages, !sources.isEmpty {
                anyFrameHasDerivationSource = true
                let matchesSource = sources.contains { src in
                    guard src.sopInstanceUID == sourceUID else { return false }
                    if let reqFrame = sourceFrameNumber, let srcFrame = src.referencedFrameNumber {
                        return reqFrame == srcFrame
                    }
                    return true
                }
                if matchesSource {
                    matchedFrames.append(idx)
                }
            }
        }

        if anyFrameHasDerivationSource && !matchedFrames.isEmpty {
            return matchedFrames
        }
        return allFrames
    }

    private static func sampleCoordinates(
        for points: [(column: Double, row: Double)],
        columns: Int,
        rows: Int
    ) -> [(col: Int, row: Int)] {
        func clampPixel(_ col: Double, _ row: Double) -> (col: Int, row: Int)? {
            let c = Int(col.rounded())
            let r = Int(row.rounded())
            guard c >= 0, c < columns, r >= 0, r < rows else { return nil }
            return (c, r)
        }

        var samples: [(col: Int, row: Int)] = []
        if points.count == 2 {
            // Sample 11 points evenly along the line segment (including endpoints and midpoint)
            let p0 = points[0]
            let p1 = points[1]
            let steps = 10
            for i in 0...steps {
                let t = Double(i) / Double(steps)
                let col = p0.column + (p1.column - p0.column) * t
                let row = p0.row + (p1.row - p0.row) * t
                if let px = clampPixel(col, row) {
                    samples.append(px)
                }
            }
        } else {
            // Sample all vertices and the centroid
            var sumCol = 0.0
            var sumRow = 0.0
            for pt in points {
                sumCol += pt.column
                sumRow += pt.row
                if let px = clampPixel(pt.column, pt.row) {
                    samples.append(px)
                }
            }
            let centroidCol = sumCol / Double(points.count)
            let centroidRow = sumRow / Double(points.count)
            if let centroidPx = clampPixel(centroidCol, centroidRow) {
                samples.append(centroidPx)
            }
        }
        return samples
    }
}
