//
// DICOMImageCalibration.swift
// DICOMKit
//
// Shared physical pixel-spacing calibration and patient-coordinate (LPS) image
// plane geometry for DICOM images, Enhanced Multi-Frame functional groups,
// Ultrasound region calibration, and Structured Report measurement generation.
//
// Reference: PS3.3 C.7.6.2 (Image Plane Module)
// Reference: PS3.3 C.7.6.16.2.1 (Pixel Measures Macro)
// Reference: PS3.3 C.7.6.16.2.3 (Plane Position (Patient) Macro)
// Reference: PS3.3 C.7.6.16.2.4 (Plane Orientation (Patient) Macro)
// Reference: PS3.3 C.7.6.16.2.8 (Frame Anatomy Macro)
// Reference: PS3.3 C.8.5.5 (US Region Calibration Module)
//

import Foundation
import DICOMCore

/// Source of physical pixel-spacing calibration for a DICOM image or frame.
public enum DICOMCalibrationSource: String, Sendable, Equatable, Hashable, Codable {
    /// Top-level `Pixel Spacing (0028,0030)`.
    case pixelSpacing = "PIXEL_SPACING"
    /// Per-Frame Functional Groups `Pixel Measures Sequence (0028,9110)` -> `Pixel Spacing (0028,0030)`.
    case perFramePixelMeasures = "PER_FRAME_PIXEL_MEASURES"
    /// Shared Functional Groups `Pixel Measures Sequence (0028,9110)` -> `Pixel Spacing (0028,0030)`.
    case sharedPixelMeasures = "SHARED_PIXEL_MEASURES"
    /// Ultrasound `Sequence of Ultrasound Regions (0018,6011)` (`Physical Delta X/Y` in cm).
    case ultrasoundRegions = "ULTRASOUND_REGIONS"
    /// `Imager Pixel Spacing (0018,1164)` (optionally corrected by `Estimated Radiographic Magnification Factor (0018,1114)`).
    case imagerPixelSpacing = "IMAGER_PIXEL_SPACING"
    /// `Nominal Scanned Pixel Spacing (0018,2010)`.
    case nominalScannedPixelSpacing = "NOMINAL_SCANNED_PIXEL_SPACING"
    /// Manually specified calibration.
    case manual = "MANUAL"
    /// Uncalibrated (pixel coordinates only).
    case uncalibrated = "UNCALIBRATED"
}

/// Shared physical pixel-spacing and slice-spacing calibration resolved from a `DataSet`
/// (supporting single-frame, Enhanced Multi-Frame, Ultrasound, Projection Radiography, and Secondary Capture IODs).
public struct DICOMImageCalibration: Sendable, Equatable, Hashable, Codable {
    /// Spacing between adjacent rows in millimeters (vertical step along column direction).
    public let rowSpacingMM: Double
    /// Spacing between adjacent columns in millimeters (horizontal step along row direction).
    public let columnSpacingMM: Double
    /// Slice thickness in millimeters `(0018,0050)`, if available.
    public let sliceThicknessMM: Double?
    /// Spacing between slices in millimeters `(0018,0088)`, if available.
    public let spacingBetweenSlicesMM: Double?
    /// Source attribute or functional group from which calibration was resolved.
    public let source: DICOMCalibrationSource

    /// Creates an explicit image calibration.
    public init(
        rowSpacingMM: Double,
        columnSpacingMM: Double,
        sliceThicknessMM: Double? = nil,
        spacingBetweenSlicesMM: Double? = nil,
        source: DICOMCalibrationSource = .manual
    ) {
        self.rowSpacingMM = rowSpacingMM
        self.columnSpacingMM = columnSpacingMM
        self.sliceThicknessMM = sliceThicknessMM
        self.spacingBetweenSlicesMM = spacingBetweenSlicesMM
        self.source = source
    }

    /// Uncalibrated fallback (1.0 px = 1.0 px, `isCalibrated == false`).
    public static let uncalibrated = DICOMImageCalibration(
        rowSpacingMM: 1.0,
        columnSpacingMM: 1.0,
        sliceThicknessMM: nil,
        spacingBetweenSlicesMM: nil,
        source: .uncalibrated
    )

    /// Whether physical millimeter calibration is available and valid.
    public var isCalibrated: Bool {
        source != .uncalibrated && rowSpacingMM > 0 && columnSpacingMM > 0 && rowSpacingMM.isFinite && columnSpacingMM.isFinite
    }

    ///Effective Z spacing in millimeters (`spacingBetweenSlicesMM` if positive, otherwise `sliceThicknessMM`).
    public var effectiveZSpacingMM: Double? {
        if let sbs = spacingBetweenSlicesMM, sbs > 0 {
            return sbs
        }
        if let st = sliceThicknessMM, st > 0 {
            return st
        }
        return nil
    }

    /// Resolves physical calibration from a DICOM `DataSet` for a specific 0-based `frameIndex`.
    ///
    /// Resolution priority per DICOM PS3.3:
    /// 1. Top-level `Pixel Spacing (0028,0030)`
    /// 2. Per-frame `PerFrameFunctionalGroupsSequence (5200,9230)[frameIndex]` -> `PixelMeasuresSequence (0028,9110)`
    /// 3. Shared `SharedFunctionalGroupsSequence (5200,9229)` -> `PixelMeasuresSequence (0028,9110)`
    /// 4. Ultrasound `SequenceOfUltrasoundRegions (0018,6011)` where `PhysicalUnitsXDirection (0018,6024) == 3` (cm)
    /// 5. `ImagerPixelSpacing (0018,1164)` (corrected by `EstimatedRadiographicMagnificationFactor (0018,1114)` if > 0)
    /// 6. `NominalScannedPixelSpacing (0018,2010)`
    public init(from dataSet: DataSet, frameIndex: Int = 0) {
        let topSliceThickness = Self.parseSingleDouble(from: dataSet.string(for: .sliceThickness))
        let topSpacingBetweenSlices = Self.parseSingleDouble(from: dataSet.string(for: .spacingBetweenSlices))

        // 1. Top-level Pixel Spacing (0028,0030)
        if let pair = Self.parseSpacingPair(from: dataSet.string(for: .pixelSpacing)) {
            self.init(
                rowSpacingMM: pair.row,
                columnSpacingMM: pair.col,
                sliceThicknessMM: topSliceThickness,
                spacingBetweenSlicesMM: topSpacingBetweenSlices,
                source: .pixelSpacing
            )
            return
        }

        // 2. Per-Frame Functional Groups (5200,9230) -> Pixel Measures Sequence (0028,9110)
        if let perFrameSeq = dataSet.sequence(for: .perFrameFunctionalGroupsSequence),
           frameIndex >= 0, frameIndex < perFrameSeq.count,
           let resolved = Self.resolvePixelMeasures(
               from: perFrameSeq[frameIndex],
               fallbackSliceThickness: topSliceThickness,
               fallbackSpacingBetweenSlices: topSpacingBetweenSlices,
               source: .perFramePixelMeasures
           ) {
            self = resolved
            return
        }

        // 3. Shared Functional Groups (5200,9229) -> Pixel Measures Sequence (0028,9110)
        if let sharedSeq = dataSet.sequence(for: .sharedFunctionalGroupsSequence),
           let firstShared = sharedSeq.first,
           let resolved = Self.resolvePixelMeasures(
               from: firstShared,
               fallbackSliceThickness: topSliceThickness,
               fallbackSpacingBetweenSlices: topSpacingBetweenSlices,
               source: .sharedPixelMeasures
           ) {
            self = resolved
            return
        }

        // 4. Sequence of Ultrasound Regions (0018,6011)
        let usRegionsTag = Tag(group: 0x0018, element: 0x6011)
        if let usRegions = dataSet.sequence(for: usRegionsTag) {
            let unitsXTag = Tag(group: 0x0018, element: 0x6024)
            let unitsYTag = Tag(group: 0x0018, element: 0x6026)
            let deltaXTag = Tag(group: 0x0018, element: 0x602C)
            let deltaYTag = Tag(group: 0x0018, element: 0x602E)
            for region in usRegions {
                let unitsX = region[unitsXTag]?.uint16Value ?? 0
                let unitsY = region[unitsYTag]?.uint16Value ?? 0
                // 0x0003 = cm per PS3.3 C.8.5.5.1.6
                if unitsX == 3, unitsY == 3,
                   let dx = Self.extractFloat64(from: region, tag: deltaXTag),
                   let dy = Self.extractFloat64(from: region, tag: deltaYTag) {
                    let colMM = abs(dx) * 10.0
                    let rowMM = abs(dy) * 10.0
                    if rowMM > 0, colMM > 0 {
                        self.init(
                            rowSpacingMM: rowMM,
                            columnSpacingMM: colMM,
                            sliceThicknessMM: topSliceThickness,
                            spacingBetweenSlicesMM: topSpacingBetweenSlices,
                            source: .ultrasoundRegions
                        )
                        return
                    }
                }
            }
        }

        // 5. Imager Pixel Spacing (0018,1164) with optional magnification factor (0018,1114)
        let magnificationTag = Tag(group: 0x0018, element: 0x1114)
        let magFactor: Double = {
            if let raw = dataSet.string(for: magnificationTag),
               let val = Self.parseSingleDouble(from: raw), val > 0 {
                return val
            }
            return 1.0
        }()

        if let pair = Self.parseSpacingPair(from: dataSet.string(for: .imagerPixelSpacing)) {
            self.init(
                rowSpacingMM: pair.row / magFactor,
                columnSpacingMM: pair.col / magFactor,
                sliceThicknessMM: topSliceThickness,
                spacingBetweenSlicesMM: topSpacingBetweenSlices,
                source: .imagerPixelSpacing
            )
            return
        }

        // 6. Nominal Scanned Pixel Spacing (0018,2010)
        let nominalScannedTag = Tag(group: 0x0018, element: 0x2010)
        if let pair = Self.parseSpacingPair(from: dataSet.string(for: nominalScannedTag)) {
            self.init(
                rowSpacingMM: pair.row / magFactor,
                columnSpacingMM: pair.col / magFactor,
                sliceThicknessMM: topSliceThickness,
                spacingBetweenSlicesMM: topSpacingBetweenSlices,
                source: .nominalScannedPixelSpacing
            )
            return
        }

        self = .uncalibrated
    }

    // MARK: - Geometric Measurement Calculations

    /// Computes the Euclidean distance in image pixels between two pixel coordinates.
    public func distancePixels(
        fromColumn col1: Double,
        row row1: Double,
        toColumn col2: Double,
        row row2: Double
    ) -> Double {
        let dx = col2 - col1
        let dy = row2 - row1
        return (dx * dx + dy * dy).squareRoot()
    }

    /// Computes the physical distance in millimeters between two pixel coordinates when calibrated,
    /// accounting for anisotropic row and column spacing:
    /// $\sqrt{(\Delta\text{col} \cdot \text{columnSpacingMM})^2 + (\Delta\text{row} \cdot \text{rowSpacingMM})^2}$.
    public func distanceMM(
        fromColumn col1: Double,
        row row1: Double,
        toColumn col2: Double,
        row row2: Double
    ) -> Double? {
        guard isCalibrated else { return nil }
        let dxMM = (col2 - col1) * columnSpacingMM
        let dyMM = (row2 - row1) * rowSpacingMM
        return (dxMM * dxMM + dyMM * dyMM).squareRoot()
    }

    /// Computes the total polyline length in millimeters across a sequence of `(column, row)` pixel points.
    public func polylineLengthMM(points: [(column: Double, row: Double)]) -> Double? {
        guard isCalibrated, points.count >= 2 else { return nil }
        var total = 0.0
        for i in 1..<points.count {
            if let seg = distanceMM(
                fromColumn: points[i - 1].column,
                row: points[i - 1].row,
                toColumn: points[i].column,
                row: points[i].row
            ) {
                total += seg
            }
        }
        return total
    }

    /// Computes the area of a polygon in square pixels using the shoelace formula.
    public func polygonAreaPixels(points: [(column: Double, row: Double)]) -> Double {
        guard points.count >= 3 else { return 0 }
        var sum = 0.0
        for i in 0..<points.count {
            let j = (i + 1) % points.count
            sum += points[i].column * points[j].row - points[j].column * points[i].row
        }
        return abs(sum) * 0.5
    }

    /// Computes the physical area of a polygon in square millimeters (`mm2`) when calibrated.
    public func polygonAreaMM2(points: [(column: Double, row: Double)]) -> Double? {
        guard isCalibrated, points.count >= 3 else { return nil }
        return polygonAreaPixels(points: points) * rowSpacingMM * columnSpacingMM
    }

    /// Computes the physical area of an ellipse in square millimeters (`mm2`) given major/minor axes in pixels.
    public func ellipseAreaMM2(widthPixels: Double, heightPixels: Double) -> Double? {
        guard isCalibrated, widthPixels > 0, heightPixels > 0 else { return nil }
        let aMM = (widthPixels * 0.5) * columnSpacingMM
        let bMM = (heightPixels * 0.5) * rowSpacingMM
        return Double.pi * aMM * bMM
    }

    /// Computes the angle in degrees at `vertex` between `ray1` and `ray2`, accounting for anisotropic pixel spacing when calibrated.
    public func angleDegrees(
        vertex: (column: Double, row: Double),
        ray1: (column: Double, row: Double),
        ray2: (column: Double, row: Double)
    ) -> Double {
        let sx = isCalibrated ? columnSpacingMM : 1.0
        let sy = isCalibrated ? rowSpacingMM : 1.0
        let v1x = (ray1.column - vertex.column) * sx
        let v1y = (ray1.row - vertex.row) * sy
        let v2x = (ray2.column - vertex.column) * sx
        let v2y = (ray2.row - vertex.row) * sy
        let len1 = (v1x * v1x + v1y * v1y).squareRoot()
        let len2 = (v2x * v2x + v2y * v2y).squareRoot()
        guard len1 > 1e-9, len2 > 1e-9 else { return 0 }
        let cosTheta = max(-1.0, min(1.0, (v1x * v2x + v1y * v2y) / (len1 * len2)))
        return acos(cosTheta) * 180.0 / Double.pi
    }

    // MARK: - Private Parsing Helpers

    private static func resolvePixelMeasures(
        from functionalGroupItem: SequenceItem,
        fallbackSliceThickness: Double?,
        fallbackSpacingBetweenSlices: Double?,
        source: DICOMCalibrationSource
    ) -> DICOMImageCalibration? {
        guard let pmSeq = functionalGroupItem[.pixelMeasuresSequence]?.sequenceItems,
              let pmItem = pmSeq.first else {
            return nil
        }
        guard let pair = parseSpacingPair(from: pmItem.string(for: .pixelSpacing)) else {
            return nil
        }
        let st = parseSingleDouble(from: pmItem.string(for: .sliceThickness)) ?? fallbackSliceThickness
        let sbs = parseSingleDouble(from: pmItem.string(for: .spacingBetweenSlices)) ?? fallbackSpacingBetweenSlices
        return DICOMImageCalibration(
            rowSpacingMM: pair.row,
            columnSpacingMM: pair.col,
            sliceThicknessMM: st,
            spacingBetweenSlicesMM: sbs,
            source: source
        )
    }

    fileprivate static func parseSpacingPair(from string: String?) -> (row: Double, col: Double)? {
        guard let raw = string else { return nil }
        let parts = raw.split(separator: "\\").compactMap {
            Double($0.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        guard parts.count >= 2, parts[0] > 0, parts[1] > 0, parts[0].isFinite, parts[1].isFinite else {
            return nil
        }
        return (row: parts[0], col: parts[1])
    }

    fileprivate static func parseSingleDouble(from string: String?) -> Double? {
        guard let raw = string else { return nil }
        let first = raw.split(separator: "\\").first ?? Substring(raw)
        guard let val = Double(first.trimmingCharacters(in: .whitespacesAndNewlines)), val.isFinite else {
            return nil
        }
        return val
    }

    private static func extractFloat64(from item: SequenceItem, tag: Tag) -> Double? {
        if let element = item[tag] {
            if let val = element.float64Value {
                return val
            }
            if element.valueData.count >= 8 {
                let bits = element.valueData.withUnsafeBytes { $0.load(as: UInt64.self) }
                return Double(bitPattern: UInt64(littleEndian: bits))
            }
            if let str = item.string(for: tag), let val = Double(str.trimmingCharacters(in: .whitespaces)) {
                return val
            }
        }
        return nil
    }
}

/// Patient-coordinate (LPS: +X = Left, +Y = Posterior, +Z = Superior) image plane geometry
/// resolved from top-level Image Plane attributes or Enhanced Multi-Frame `PlanePositionSequence` / `PlaneOrientationSequence`.
public struct DICOMImagePlane: Sendable, Equatable, Hashable {
    /// `Image Position (Patient) (0020,0032)` — 3D patient LPS coordinates `(x, y, z)` of the center of the top-left pixel, in mm.
    public let origin: [Double]
    /// Unit vector along a row (towards increasing column index) from `Image Orientation (Patient) (0020,0037)[0..<3]`.
    public let rowDirection: [Double]
    /// Unit vector down a column (towards increasing row index) from `Image Orientation (Patient) (0020,0037)[3..<6]`.
    public let columnDirection: [Double]
    /// Spacing between adjacent rows in mm.
    public let rowSpacingMM: Double
    /// Spacing between adjacent columns in mm.
    public let columnSpacingMM: Double
    /// `Frame of Reference UID (0020,0052)`, if present.
    public let frameOfReferenceUID: String?

    public init(
        origin: [Double],
        rowDirection: [Double],
        columnDirection: [Double],
        rowSpacingMM: Double,
        columnSpacingMM: Double,
        frameOfReferenceUID: String? = nil
    ) {
        self.origin = origin
        self.rowDirection = rowDirection
        self.columnDirection = columnDirection
        self.rowSpacingMM = rowSpacingMM
        self.columnSpacingMM = columnSpacingMM
        self.frameOfReferenceUID = frameOfReferenceUID
    }

    /// Resolves the 3D patient image plane for a given `DataSet` and 0-based `frameIndex`.
    ///
    /// Supports both legacy top-level `ImagePositionPatient (0020,0032)` + `ImageOrientationPatient (0020,0037)`
    /// and Enhanced Multi-Frame `PerFrameFunctionalGroupsSequence (5200,9230)` / `SharedFunctionalGroupsSequence (5200,9229)`
    /// (`PlanePositionSequence (0020,9113)` and `PlaneOrientationSequence (0020,9116)`).
    public init?(from dataSet: DataSet, frameIndex: Int = 0) {
        let calibration = DICOMImageCalibration(from: dataSet, frameIndex: frameIndex)
        guard calibration.isCalibrated else { return nil }

        let position = Self.resolveImagePosition(from: dataSet, frameIndex: frameIndex)
        let orientation = Self.resolveImageOrientation(from: dataSet, frameIndex: frameIndex)

        guard let pos = position, pos.count >= 3,
              let orient = orientation, orient.count >= 6 else {
            return nil
        }

        self.init(
            origin: Array(pos[0..<3]),
            rowDirection: Array(orient[0..<3]),
            columnDirection: Array(orient[3..<6]),
            rowSpacingMM: calibration.rowSpacingMM,
            columnSpacingMM: calibration.columnSpacingMM,
            frameOfReferenceUID: dataSet.string(for: .frameOfReferenceUID)
        )
    }

    /// Transforms a 2D sub-pixel image coordinate `(column, row)` into 3D patient LPS coordinates `(x, y, z)` in millimeters
    /// per DICOM PS3.3 C.7.6.2.1.1.
    public func patientCoordinate(column: Double, row: Double) -> (x: Double, y: Double, z: Double) {
        let alongRow = column * columnSpacingMM
        let downColumn = row * rowSpacingMM
        let x = origin[0] + rowDirection[0] * alongRow + columnDirection[0] * downColumn
        let y = origin[1] + rowDirection[1] * alongRow + columnDirection[1] * downColumn
        let z = origin[2] + rowDirection[2] * alongRow + columnDirection[2] * downColumn
        return (x, y, z)
    }

    /// Computes a heuristic anatomical laterality (`Left (7771000, SCT)` vs `Right (24028007, SCT)`)
    /// from the 3D patient LPS $X$-coordinate centroid of the measurement points.
    ///
    /// In the DICOM Patient-Based Coordinate System (PS3.3 C.7.6.2.1.1), $+X$ is directed toward the
    /// patient's **Left** and $-X$ is directed toward the patient's **Right**, invariant to viewport
    /// flipping or rotation.
    ///
    /// - Parameters:
    ///   - points: Measurement coordinates `(column, row)` in image pixel space.
    ///   - deadbandMM: Midline deadband around $X = 0$ in millimeters (default: `15.0` mm) inside which
    ///     no unilateral laterality is inferred.
    /// - Returns: `SNOMEDCode.left.concept` when $X > \text{deadbandMM}$, `SNOMEDCode.right.concept` when $X < -\text{deadbandMM}$, or `nil`.
    public func suggestedLaterality(
        forPoints points: [(column: Double, row: Double)],
        deadbandMM: Double = 15.0
    ) -> CodedConcept? {
        guard !points.isEmpty else { return nil }
        var sumX = 0.0
        for pt in points {
            sumX += patientCoordinate(column: pt.column, row: pt.row).x
        }
        let meanX = sumX / Double(points.count)
        if meanX > deadbandMM {
            return SNOMEDCode.left.concept
        } else if meanX < -deadbandMM {
            return SNOMEDCode.right.concept
        }
        return nil
    }

    // MARK: - Image / Frame Metadata Laterality & Anatomy Extraction

    /// Extracts explicit image-level or frame-level laterality from `FrameLaterality (0020,9072)`,
    /// `ImageLaterality (0020,0062)`, or `Laterality (0020,0060)` when present in `dataSet`.
    public static func explicitImageLaterality(from dataSet: DataSet, frameIndex: Int = 0) -> CodedConcept? {
        // 1. Per-frame Frame Anatomy Sequence (0020,9071) -> Frame Laterality (0020,9072)
        if let perFrameSeq = dataSet.sequence(for: .perFrameFunctionalGroupsSequence),
           frameIndex >= 0, frameIndex < perFrameSeq.count,
           let faSeq = perFrameSeq[frameIndex][.frameAnatomySequence]?.sequenceItems,
           let faItem = faSeq.first,
           let code = faItem.string(for: .frameLaterality),
           let concept = SRClinicalCatalog.lateralityConcept(forCodeString: code) {
            return concept
        }

        // 2. Shared Frame Anatomy Sequence (0020,9071) -> Frame Laterality (0020,9072)
        if let sharedSeq = dataSet.sequence(for: .sharedFunctionalGroupsSequence),
           let firstShared = sharedSeq.first,
           let faSeq = firstShared[.frameAnatomySequence]?.sequenceItems,
           let faItem = faSeq.first,
           let code = faItem.string(for: .frameLaterality),
           let concept = SRClinicalCatalog.lateralityConcept(forCodeString: code) {
            return concept
        }

        // 3. Top-level Frame Laterality (0020,9072), Image Laterality (0020,0062), or Laterality (0020,0060)
        for tag in [Tag.frameLaterality, Tag.imageLaterality, Tag.laterality] {
            if let code = dataSet.string(for: tag),
               let concept = SRClinicalCatalog.lateralityConcept(forCodeString: code) {
                return concept
            }
        }
        return nil
    }

    // MARK: - Private Helpers

    private static func resolveImagePosition(from dataSet: DataSet, frameIndex: Int) -> [Double]? {
        if let vals = parseDoubleArray(from: dataSet.string(for: .imagePositionPatient), minCount: 3) {
            return vals
        }
        if let perFrameSeq = dataSet.sequence(for: .perFrameFunctionalGroupsSequence),
           frameIndex >= 0, frameIndex < perFrameSeq.count,
           let planeSeq = perFrameSeq[frameIndex][.planePositionSequence]?.sequenceItems,
           let planeItem = planeSeq.first,
           let vals = parseDoubleArray(from: planeItem.string(for: .imagePositionPatient), minCount: 3) {
            return vals
        }
        if let sharedSeq = dataSet.sequence(for: .sharedFunctionalGroupsSequence),
           let firstShared = sharedSeq.first,
           let planeSeq = firstShared[.planePositionSequence]?.sequenceItems,
           let planeItem = planeSeq.first,
           let vals = parseDoubleArray(from: planeItem.string(for: .imagePositionPatient), minCount: 3) {
            return vals
        }
        return nil
    }

    private static func resolveImageOrientation(from dataSet: DataSet, frameIndex: Int) -> [Double]? {
        if let vals = parseDoubleArray(from: dataSet.string(for: .imageOrientationPatient), minCount: 6) {
            return vals
        }
        if let perFrameSeq = dataSet.sequence(for: .perFrameFunctionalGroupsSequence),
           frameIndex >= 0, frameIndex < perFrameSeq.count,
           let orientSeq = perFrameSeq[frameIndex][.planeOrientationSequence]?.sequenceItems,
           let orientItem = orientSeq.first,
           let vals = parseDoubleArray(from: orientItem.string(for: .imageOrientationPatient), minCount: 6) {
            return vals
        }
        if let sharedSeq = dataSet.sequence(for: .sharedFunctionalGroupsSequence),
           let firstShared = sharedSeq.first,
           let orientSeq = firstShared[.planeOrientationSequence]?.sequenceItems,
           let orientItem = orientSeq.first,
           let vals = parseDoubleArray(from: orientItem.string(for: .imageOrientationPatient), minCount: 6) {
            return vals
        }
        return nil
    }

    private static func parseDoubleArray(from string: String?, minCount: Int) -> [Double]? {
        guard let raw = string else { return nil }
        let values = raw.split(separator: "\\").compactMap {
            Double($0.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        guard values.count >= minCount, values.allSatisfy(\.isFinite) else { return nil }
        return values
    }
}
