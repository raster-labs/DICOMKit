//
// SharedClinicalSRGenerator.swift
// DICOMKit
//
// Shared, high-level anatomical measurement and Structured Report (SR) generation API
// in DICOMKit, usable by any SDK consumer, CLI tool, or viewer (DICOMStudio).
//
// Supports:
// - Direct construction of anatomically identified measurements (e.g. Left Kidney Length,
//   Right Kidney Length, Liver Lesion Diameter, Aortic Diameter)
// - Automatic extraction and calibration of measurements from viewer annotations
//   (`DICOMAnnotation`), DICOM `DataSet` image headers, and DICOM `Segmentation` masks
// - Automatic grouping of multiple measurements of the same anatomical target (e.g. Length + Width
//   of the Left Kidney) into a single PS3.16 TID 1501 `Measurement Group (125007, DCM)` while
//   keeping bilateral structures (`Left Kidney` vs `Right Kidney`) in distinct groups
// - Generation of conformant PS3.16 TID 1500 Measurement Reports and Diagnostic Comprehensive SRs
//

import Foundation
import DICOMCore

/// An anatomically identified quantitative clinical measurement for DICOM Structured Reporting.
///
/// Separates:
/// 1. The quantitative result (`value`, `unit`, `measurementConcept`)
/// 2. The anatomical and clinical context (`trackingIdentifier`, `trackingUID`, `findingSite`, `laterality`, `finding`, `topographicalModifier`)
/// 3. The spatial and source evidence (`sourceImage`, `graphicType`, `graphicData`, `referencedSegmentNumber`)
public struct AnatomicalMeasurement: Sendable, Equatable, Hashable, Identifiable {
    public var id: UUID
    /// Human-readable target identifier — TID 1501 Row 2 `Tracking Identifier (112039, DCM)`.
    public var trackingIdentifier: String
    /// Globally unique target UID — TID 1501 Row 3 `Tracking Unique Identifier (112040, DCM)`.
    public var trackingUID: String
    /// Quantitative measurement concept — TID 300 Row 1 Concept Name (e.g. `Length (410668003, SCT)`, `Diameter (81827009, SCT)`).
    public var measurementConcept: CodedConcept
    /// Numeric measurement result.
    public var value: Double
    /// Coded UCUM measurement unit (e.g. `(mm, UCUM, "mm")`, `(mm2, UCUM, "square millimeter")`).
    public var unit: CodedConcept
    /// Optional clinical finding — TID 1501 Row 3b `Finding (121071, DCM)` (e.g. `(52988006, SCT, "Lesion")`).
    public var finding: CodedConcept?
    /// Optional anatomical structure — TID 1501 Row 6 `Finding Site (363698007, SCT)` (e.g. `(64033007, SCT, "Kidney")`).
    public var findingSite: CodedConcept?
    /// Optional anatomical laterality — TID 1501 Row 7 `Laterality (272741003, SCT)` nested under `Finding Site` (e.g. `(7771000, SCT, "Left")`).
    public var laterality: CodedConcept?
    /// Optional topographical modifier — TID 1501 Row 8 `Topographical modifier (106233006, SCT)` nested under `Finding Site`.
    public var topographicalModifier: CodedConcept?
    /// Optional activity session — TID 1501 Row 1b `Activity Session (C67447, NCIt)`.
    public var activitySession: String?
    /// Optional longitudinal time point — TID 1501 Row 4 / TID 1502 Row 3 `Time Point (C2348792, UMLS)`.
    public var timePoint: String?
    /// Optional comment text — TID 1501 Row 12 `Comment (121106, DCM)`.
    public var comment: String?
    /// Optional referenced source image (`SOPClassUID`, `SOPInstanceUID`, optional `frameNumbers`, optional `presentationStateReference`).
    public var sourceImage: ImageReference?
    /// Optional 2D spatial coordinate graphic type (`POINT`, `POLYLINE`, `CIRCLE`, `ELLIPSE`, `MULTIPOINT`).
    public var graphicType: GraphicType?
    /// Optional 2D spatial coordinate data `[col1, row1, col2, row2, ...]` in image pixels.
    public var graphicData: [Float]?
    /// Optional 3D spatial coordinate graphic type (`SCOORD3D`).
    public var graphicType3D: GraphicType3D?
    /// Optional 3D spatial coordinate data `[x1, y1, z1, ...]` in patient LPS millimeters.
    public var graphicData3D: [Float]?
    /// Optional 3D Frame of Reference UID `(0020,0052)` for `SCOORD3D`.
    public var frameOfReferenceUID: String?
    /// Optional referenced DICOM Segmentation SOP Class UID.
    public var segmentationSOPClassUID: String?
    /// Optional referenced DICOM Segmentation SOP Instance UID.
    public var segmentationSOPInstanceUID: String?
    /// Optional referenced DICOM Segmentation Segment Number `(0062,000B)`.
    public var referencedSegmentNumber: Int?
    /// Optional referenced DICOM Segmentation Frame Numbers `(0008,1160)`.
    public var referencedSegmentationFrameNumbers: [Int]?

    public init(
        id: UUID = UUID(),
        trackingIdentifier: String,
        trackingUID: String? = nil,
        measurementConcept: CodedConcept = SNOMEDCode.length.concept,
        value: Double,
        unit: CodedConcept = SRClinicalCatalog.ucumMillimeter,
        finding: CodedConcept? = nil,
        findingSite: CodedConcept? = nil,
        laterality: CodedConcept? = nil,
        topographicalModifier: CodedConcept? = nil,
        activitySession: String? = nil,
        timePoint: String? = nil,
        comment: String? = nil,
        sourceImage: ImageReference? = nil,
        graphicType: GraphicType? = nil,
        graphicData: [Float]? = nil,
        graphicType3D: GraphicType3D? = nil,
        graphicData3D: [Float]? = nil,
        frameOfReferenceUID: String? = nil,
        segmentationSOPClassUID: String? = nil,
        segmentationSOPInstanceUID: String? = nil,
        referencedSegmentNumber: Int? = nil,
        referencedSegmentationFrameNumbers: [Int]? = nil
    ) {
        self.id = id
        self.trackingIdentifier = trackingIdentifier
        self.trackingUID = trackingUID ?? UIDGenerator.generateUID().value
        self.measurementConcept = measurementConcept

        // Automatically normalize pre-coordinated anatomy (e.g. Left kidney -> Kidney + Left)
        if let rawSite = findingSite {
            let decomposed = SRClinicalCatalog.decomposeAnatomicConcept(rawSite, modifier: laterality)
            self.findingSite = decomposed.findingSite
            self.laterality = laterality ?? decomposed.laterality
        } else {
            self.findingSite = nil
            self.laterality = laterality
        }

        self.value = value
        self.unit = unit
        self.finding = finding
        self.topographicalModifier = topographicalModifier
        self.activitySession = activitySession
        self.timePoint = timePoint
        self.comment = comment
        self.sourceImage = sourceImage
        self.graphicType = graphicType
        self.graphicData = graphicData
        self.graphicType3D = graphicType3D
        self.graphicData3D = graphicData3D
        self.frameOfReferenceUID = frameOfReferenceUID
        self.segmentationSOPClassUID = segmentationSOPClassUID
        self.segmentationSOPInstanceUID = segmentationSOPInstanceUID
        self.referencedSegmentNumber = referencedSegmentNumber
        self.referencedSegmentationFrameNumbers = referencedSegmentationFrameNumbers
    }

    /// Formatted human-readable summary label (e.g. `"Left Kidney Length: 86.4 mm"` or `"Liver Lesion Diameter: 24.0 mm"`).
    public var formattedDisplayLabel: String {
        let conceptName = measurementConcept.codeMeaning
        let prefix: String
        if trackingIdentifier.lowercased().hasSuffix(conceptName.lowercased()) {
            prefix = trackingIdentifier
        } else {
            prefix = "\(trackingIdentifier) \(conceptName)"
        }
        let unitText: String
        switch unit.codeValue {
        case "[hnsf'U]": unitText = "HU"
        case "deg": unitText = "°"
        case "mm2": unitText = "mm²"
        case "cm2": unitText = "cm²"
        case "mm3": unitText = "mm³"
        case "cm3": unitText = "cm³"
        case "{pixels}": unitText = "px"
        default: unitText = unit.codeValue
        }
        return String(format: "%@: %.1f %@", prefix, value, unitText)
    }

    // MARK: - Standard Clinical Convenience Factories

    /// Creates a **Left Kidney Length** measurement in millimeters:
    /// - `Tracking Identifier`: `"Left Kidney"`
    /// - `Finding Site`: `(64033007, SCT, "Kidney")`
    /// - `Laterality`: `(7771000, SCT, "Left")`
    /// - `Measurement Concept`: `(410668003, SCT, "Length")`
    /// - `Unit`: `(mm, UCUM, "mm")`
    public static func leftKidneyLength(
        _ valueMM: Double,
        sourceImage: ImageReference? = nil,
        graphicType: GraphicType? = nil,
        graphicData: [Float]? = nil,
        trackingUID: String? = nil
    ) -> AnatomicalMeasurement {
        AnatomicalMeasurement(
            trackingIdentifier: "Left Kidney",
            trackingUID: trackingUID,
            measurementConcept: SNOMEDCode.length.concept,
            value: valueMM,
            unit: SRClinicalCatalog.ucumMillimeter,
            findingSite: SNOMEDCode.kidney.concept,
            laterality: SNOMEDCode.left.concept,
            sourceImage: sourceImage,
            graphicType: graphicType ?? (graphicData?.count == 4 ? .polyline : nil),
            graphicData: graphicData
        )
    }

    /// Creates a **Right Kidney Length** measurement in millimeters:
    /// - `Tracking Identifier`: `"Right Kidney"`
    /// - `Finding Site`: `(64033007, SCT, "Kidney")`
    /// - `Laterality`: `(24028007, SCT, "Right")`
    /// - `Measurement Concept`: `(410668003, SCT, "Length")`
    /// - `Unit`: `(mm, UCUM, "mm")`
    public static func rightKidneyLength(
        _ valueMM: Double,
        sourceImage: ImageReference? = nil,
        graphicType: GraphicType? = nil,
        graphicData: [Float]? = nil,
        trackingUID: String? = nil
    ) -> AnatomicalMeasurement {
        AnatomicalMeasurement(
            trackingIdentifier: "Right Kidney",
            trackingUID: trackingUID,
            measurementConcept: SNOMEDCode.length.concept,
            value: valueMM,
            unit: SRClinicalCatalog.ucumMillimeter,
            findingSite: SNOMEDCode.kidney.concept,
            laterality: SNOMEDCode.right.concept,
            sourceImage: sourceImage,
            graphicType: graphicType ?? (graphicData?.count == 4 ? .polyline : nil),
            graphicData: graphicData
        )
    }

    /// Creates a **Liver Lesion Diameter** measurement in millimeters:
    /// - `Tracking Identifier`: `"Liver Lesion"`
    /// - `Finding`: `(52988006, SCT, "Lesion")`
    /// - `Finding Site`: `(10200004, SCT, "Liver")`
    /// - `Measurement Concept`: `(81827009, SCT, "Diameter")`
    /// - `Unit`: `(mm, UCUM, "mm")`
    public static func liverLesionDiameter(
        _ valueMM: Double,
        sourceImage: ImageReference? = nil,
        graphicType: GraphicType? = nil,
        graphicData: [Float]? = nil,
        trackingUID: String? = nil
    ) -> AnatomicalMeasurement {
        AnatomicalMeasurement(
            trackingIdentifier: "Liver Lesion",
            trackingUID: trackingUID,
            measurementConcept: SNOMEDCode.diameter.concept,
            value: valueMM,
            unit: SRClinicalCatalog.ucumMillimeter,
            finding: SNOMEDCode.lesion.concept,
            findingSite: SNOMEDCode.liver.concept,
            sourceImage: sourceImage,
            graphicType: graphicType ?? (graphicData?.count == 4 ? .polyline : nil),
            graphicData: graphicData
        )
    }

    /// Creates an **Aortic Diameter** measurement in millimeters:
    /// - `Tracking Identifier`: `"Aorta"`
    /// - `Finding Site`: `(15825003, SCT, "Aorta")`
    /// - `Measurement Concept`: `(81827009, SCT, "Diameter")`
    /// - `Unit`: `(mm, UCUM, "mm")`
    public static func aorticDiameter(
        _ valueMM: Double,
        sourceImage: ImageReference? = nil,
        graphicType: GraphicType? = nil,
        graphicData: [Float]? = nil,
        trackingUID: String? = nil
    ) -> AnatomicalMeasurement {
        AnatomicalMeasurement(
            trackingIdentifier: "Aorta",
            trackingUID: trackingUID,
            measurementConcept: SNOMEDCode.diameter.concept,
            value: valueMM,
            unit: SRClinicalCatalog.ucumMillimeter,
            findingSite: SNOMEDCode.aorta.concept,
            sourceImage: sourceImage,
            graphicType: graphicType ?? (graphicData?.count == 4 ? .polyline : nil),
            graphicData: graphicData
        )
    }

    /// Creates an `AnatomicalMeasurement` from an `SRClinicalCatalog.AnatomicalMeasurementPreset`.
    public static func fromPreset(
        _ preset: SRClinicalCatalog.AnatomicalMeasurementPreset,
        value: Double,
        unit: CodedConcept? = nil,
        sourceImage: ImageReference? = nil,
        graphicType: GraphicType? = nil,
        graphicData: [Float]? = nil,
        trackingUID: String? = nil
    ) -> AnatomicalMeasurement {
        AnatomicalMeasurement(
            trackingIdentifier: preset.trackingIdentifier,
            trackingUID: trackingUID,
            measurementConcept: preset.measurementConcept,
            value: value,
            unit: unit ?? preset.defaultUnit,
            finding: preset.finding,
            findingSite: preset.findingSite,
            laterality: preset.laterality,
            sourceImage: sourceImage,
            graphicType: graphicType,
            graphicData: graphicData
        )
    }
}

/// Clinical narrative sections for a Diagnostic Comprehensive SR or Basic Text SR.
public struct ClinicalSRNarrative: Sendable, Equatable, Hashable {
    public var clinicalHistory: String
    public var findings: String
    public var impression: String
    public var recommendations: String
    public var additionalSections: [(heading: CodedConcept, text: String)]

    public init(
        clinicalHistory: String = "",
        findings: String = "",
        impression: String = "",
        recommendations: String = "",
        additionalSections: [(heading: CodedConcept, text: String)] = []
    ) {
        self.clinicalHistory = clinicalHistory
        self.findings = findings
        self.impression = impression
        self.recommendations = recommendations
        self.additionalSections = additionalSections
    }

    public static func == (lhs: ClinicalSRNarrative, rhs: ClinicalSRNarrative) -> Bool {
        guard lhs.clinicalHistory == rhs.clinicalHistory,
              lhs.findings == rhs.findings,
              lhs.impression == rhs.impression,
              lhs.recommendations == rhs.recommendations,
              lhs.additionalSections.count == rhs.additionalSections.count else {
            return false
        }
        for (l, r) in zip(lhs.additionalSections, rhs.additionalSections) {
            if l.heading != r.heading || l.text != r.text { return false }
        }
        return true
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(clinicalHistory)
        hasher.combine(findings)
        hasher.combine(impression)
        hasher.combine(recommendations)
        for sec in additionalSections {
            hasher.combine(sec.heading)
            hasher.combine(sec.text)
        }
    }
}

/// Patient, study, observer, and document metadata for `SharedClinicalSRGenerator`.
public struct ClinicalSRMetadata: Sendable, Equatable, Hashable {
    public var documentTitle: CodedConcept
    public var procedureReported: CodedConcept
    public var sopInstanceUID: String?
    public var studyInstanceUID: String?
    public var seriesInstanceUID: String?
    public var seriesNumber: String
    public var seriesDescription: String
    public var instanceNumber: String
    public var patientID: String?
    public var patientName: String?
    public var patientBirthDate: String?
    public var patientSex: String?
    public var studyDate: String?
    public var studyTime: String?
    public var accessionNumber: String?
    public var studyID: String?
    public var studyDescription: String?
    public var referringPhysicianName: String?
    public var manufacturer: String?
    public var authorName: String?
    public var authorOrganization: String?
    public var deviceObserverUID: String
    public var deviceObserverName: String
    public var completionFlag: CompletionFlag
    public var verificationFlag: VerificationFlag
    public var preliminaryFlag: PreliminaryFlag?
    public var verifyingObservers: [VerifyingObserver]

    public init(
        documentTitle: CodedConcept = MeasurementReportDocumentTitle.imagingMeasurementReport,
        procedureReported: CodedConcept = CodedConcept(codeValue: "363679005", scheme: .SCT, codeMeaning: "Imaging procedure"),
        sopInstanceUID: String? = nil,
        studyInstanceUID: String? = nil,
        seriesInstanceUID: String? = nil,
        seriesNumber: String = "9002",
        seriesDescription: String = "Structured Reports",
        instanceNumber: String = "1",
        patientID: String? = nil,
        patientName: String? = nil,
        patientBirthDate: String? = nil,
        patientSex: String? = nil,
        studyDate: String? = nil,
        studyTime: String? = nil,
        accessionNumber: String? = nil,
        studyID: String? = nil,
        studyDescription: String? = nil,
        referringPhysicianName: String? = nil,
        manufacturer: String? = "DICOMKit",
        authorName: String? = nil,
        authorOrganization: String? = nil,
        deviceObserverUID: String = UIDGenerator.defaultRoot,
        deviceObserverName: String = "DICOMKit",
        completionFlag: CompletionFlag = .complete,
        verificationFlag: VerificationFlag = .unverified,
        preliminaryFlag: PreliminaryFlag? = nil,
        verifyingObservers: [VerifyingObserver] = []
    ) {
        self.documentTitle = documentTitle
        self.procedureReported = procedureReported
        self.sopInstanceUID = sopInstanceUID
        self.studyInstanceUID = studyInstanceUID
        self.seriesInstanceUID = seriesInstanceUID
        self.seriesNumber = seriesNumber
        self.seriesDescription = seriesDescription
        self.instanceNumber = instanceNumber
        self.patientID = patientID
        self.patientName = patientName
        self.patientBirthDate = patientBirthDate
        self.patientSex = patientSex
        self.studyDate = studyDate
        self.studyTime = studyTime
        self.accessionNumber = accessionNumber
        self.studyID = studyID
        self.studyDescription = studyDescription
        self.referringPhysicianName = referringPhysicianName
        self.manufacturer = manufacturer
        self.authorName = authorName
        self.authorOrganization = authorOrganization
        self.deviceObserverUID = deviceObserverUID
        self.deviceObserverName = deviceObserverName
        self.completionFlag = completionFlag
        self.verificationFlag = verificationFlag
        self.preliminaryFlag = preliminaryFlag
        self.verifyingObservers = verifyingObservers
    }

    /// Populates missing patient and study fields from a source image `DataSet`.
    public func mergingDemographics(from dataSet: DataSet?) -> ClinicalSRMetadata {
        guard let ds = dataSet else { return self }
        var copy = self
        if copy.studyInstanceUID == nil || copy.studyInstanceUID?.isEmpty == true {
            copy.studyInstanceUID = ds.string(for: .studyInstanceUID)
        }
        if copy.patientID == nil || copy.patientID?.isEmpty == true {
            copy.patientID = ds.string(for: .patientID)
        }
        if copy.patientName == nil || copy.patientName?.isEmpty == true {
            copy.patientName = ds.string(for: .patientName)
        }
        if copy.patientBirthDate == nil || copy.patientBirthDate?.isEmpty == true {
            copy.patientBirthDate = ds.string(for: .patientBirthDate)
        }
        if copy.patientSex == nil || copy.patientSex?.isEmpty == true {
            copy.patientSex = ds.string(for: .patientSex)
        }
        if copy.studyDate == nil || copy.studyDate?.isEmpty == true {
            copy.studyDate = ds.string(for: .studyDate)
        }
        if copy.studyTime == nil || copy.studyTime?.isEmpty == true {
            copy.studyTime = ds.string(for: .studyTime)
        }
        if copy.accessionNumber == nil || copy.accessionNumber?.isEmpty == true {
            copy.accessionNumber = ds.string(for: .accessionNumber)
        }
        if copy.studyID == nil || copy.studyID?.isEmpty == true {
            copy.studyID = ds.string(for: .studyID)
        }
        if copy.studyDescription == nil || copy.studyDescription?.isEmpty == true {
            copy.studyDescription = ds.string(for: .studyDescription)
        }
        if copy.referringPhysicianName == nil || copy.referringPhysicianName?.isEmpty == true {
            copy.referringPhysicianName = ds.string(for: .referringPhysicianName)
        }
        if copy.manufacturer == nil || copy.manufacturer?.isEmpty == true {
            copy.manufacturer = ds.string(for: .manufacturer)
        }
        return copy
    }
}

/// Shared anatomical measurement and Structured Report generator in `DICOMKit`.
public enum SharedClinicalSRGenerator: Sendable {

    // MARK: - 1. Convert Viewer / GSPS Annotations -> AnatomicalMeasurements

    /// Converts high-level `[DICOMAnnotation]` (from a viewer or Softcopy Presentation State)
    /// into `[AnatomicalMeasurement]`, automatically applying image pixel calibration,
    /// DICOM Segmentation mask matching, and patient-coordinate (LPS) laterality when available.
    public static func anatomicalMeasurements(
        from annotations: [DICOMAnnotation],
        sourceDataSet: DataSet? = nil,
        defaultImageReference: ImageReference? = nil,
        presentationStateReference: ReferencedSOP? = nil,
        imageWidth: Int = 512,
        imageHeight: Int = 512,
        calibration: DICOMImageCalibration? = nil,
        imagePlane: DICOMImagePlane? = nil,
        segmentation: (segmentation: Segmentation, pixelData: Data)? = nil
    ) -> [AnatomicalMeasurement] {
        let resolvedWidth: Int = {
            if let cols = sourceDataSet?.uint16(for: .columns), cols > 0 { return Int(cols) }
            return max(1, imageWidth)
        }()
        let resolvedHeight: Int = {
            if let rows = sourceDataSet?.uint16(for: .rows), rows > 0 { return Int(rows) }
            return max(1, imageHeight)
        }()

        let fallbackSOPClass = defaultImageReference?.sopReference.sopClassUID
            ?? sourceDataSet?.string(for: .sopClassUID)
            ?? "1.2.840.10008.5.1.4.1.1.2"
        let fallbackSOPInstance = defaultImageReference?.sopReference.sopInstanceUID
            ?? sourceDataSet?.string(for: .sopInstanceUID)
            ?? UIDGenerator.generateUID().value

        var results: [AnatomicalMeasurement] = []

        for (index, rawAnnotation) in annotations.enumerated() {
            let frameNumber = rawAnnotation.referencedFrameNumbers?.first
                ?? defaultImageReference?.frameNumbers?.first
            let zeroBasedFrame = max(0, (frameNumber ?? 1) - 1)

            let resolvedCalibration: DICOMImageCalibration = {
                if let calibration { return calibration }
                if let ds = sourceDataSet { return DICOMImageCalibration(from: ds, frameIndex: zeroBasedFrame) }
                return .uncalibrated
            }()

            let resolvedPlane: DICOMImagePlane? = {
                if let imagePlane { return imagePlane }
                if let ds = sourceDataSet { return DICOMImagePlane(from: ds, frameIndex: zeroBasedFrame) }
                return nil
            }()

            // Enrich with DICOM Segmentation if available
            let annotation: DICOMAnnotation
            var matchedSegmentContext: SegmentAnatomicalContext? = nil
            let pixelPoints = rawAnnotation.points.map {
                $0.toPixel(space: rawAnnotation.coordinateSpace, imageWidth: resolvedWidth, imageHeight: resolvedHeight)
            }
            if let segPair = segmentation {
                matchedSegmentContext = SegmentationSRBridge.matchSegment(
                    forPoints: pixelPoints,
                    sourceImageSOPInstanceUID: rawAnnotation.referencedSOPInstanceUID ?? fallbackSOPInstance,
                    sourceFrameNumber: frameNumber,
                    in: segPair.segmentation,
                    pixelData: segPair.pixelData
                )
                annotation = SegmentationSRBridge.enrichAnnotation(
                    rawAnnotation,
                    with: segPair.segmentation,
                    pixelData: segPair.pixelData,
                    imageWidth: resolvedWidth,
                    imageHeight: resolvedHeight
                )
            } else {
                annotation = rawAnnotation
            }

            let parsedLabel = DICOMAnnotationLabelParser.parse(annotation.text)
            let trackingID: String = {
                if let explicit = annotation.trackingIdentifier, !explicit.isEmpty {
                    return explicit
                }
                if let parsed = parsedLabel.trackingIdentifier, !parsed.isEmpty {
                    return parsed
                }
                if !annotation.text.isEmpty && parsedLabel.measurement == nil {
                    return annotation.text
                }
                switch annotation.kind {
                case .ruler: return "Measurement \(index + 1)"
                case .angle: return "Angle \(index + 1)"
                default: return "\(annotation.kind.rawValue.capitalized) \(index + 1)"
                }
            }()
            let trackingUID = annotation.trackingUID ?? UIDGenerator.generateUID().value

            let targetSOPClass = annotation.referencedSOPClassUID ?? fallbackSOPClass
            let targetSOPInstance = annotation.referencedSOPInstanceUID ?? fallbackSOPInstance
            let targetFrames = annotation.referencedFrameNumbers ?? defaultImageReference?.frameNumbers
            let effectivePRRef = presentationStateReference ?? defaultImageReference?.presentationStateReference

            var imageRef = ImageReference(
                sopClassUID: targetSOPClass,
                sopInstanceUID: targetSOPInstance,
                frameNumbers: targetFrames,
                presentationStateReference: effectivePRRef
            )
            if let segNum = annotation.referencedSegmentNumber {
                imageRef = imageRef.withSegmentNumbers([segNum])
            }

            let (gType, gData) = scoordGeometry(
                for: annotation,
                pixelPoints: pixelPoints
            )

            // Resolve anatomical site, laterality, and finding
            let finding = annotation.finding ?? parsedLabel.finding
            var findingSite: CodedConcept? = nil
            var laterality = annotation.laterality ?? parsedLabel.laterality
            if let rawSite = annotation.findingSite ?? parsedLabel.findingSite {
                let decomposed = SRClinicalCatalog.decomposeAnatomicConcept(rawSite, modifier: laterality)
                findingSite = decomposed.findingSite
                laterality = laterality ?? decomposed.laterality
            }

            // If findingSite is a paired organ and laterality is still nil, check explicit frame/image laterality or LPS patient coordinate X
            if let site = findingSite, laterality == nil, SRClinicalCatalog.isPairedAnatomicSite(site) {
                if let ds = sourceDataSet,
                   let explicitLat = DICOMImagePlane.explicitImageLaterality(from: ds, frameIndex: zeroBasedFrame) {
                    laterality = explicitLat
                } else if let plane = resolvedPlane {
                    laterality = plane.suggestedLaterality(forPoints: pixelPoints)
                }
            }

            // Resolve numeric measurements
            var effectiveMeasurements = annotation.measurements
            if effectiveMeasurements.isEmpty {
                switch annotation.kind {
                case .ruler:
                    if pixelPoints.count >= 2 {
                        let concept = parsedLabel.measurementConcept
                            ?? parsedLabel.measurement?.concept
                            ?? SNOMEDCode.length.concept
                        if resolvedCalibration.isCalibrated,
                           let distMM = resolvedCalibration.distanceMM(
                               fromColumn: pixelPoints[0].column,
                               row: pixelPoints[0].row,
                               toColumn: pixelPoints[1].column,
                               row: pixelPoints[1].row
                           ) {
                            effectiveMeasurements = [DICOMAnnotationMeasurement(
                                concept: concept,
                                value: distMM,
                                units: SRClinicalCatalog.ucumMillimeter
                            )]
                        } else if let m = parsedLabel.measurement {
                            effectiveMeasurements = [m]
                        } else {
                            let pxDist = resolvedCalibration.distancePixels(
                                fromColumn: pixelPoints[0].column,
                                row: pixelPoints[0].row,
                                toColumn: pixelPoints[1].column,
                                row: pixelPoints[1].row
                            )
                            effectiveMeasurements = [.lengthPixels(pxDist)]
                        }
                    }
                case .angle:
                    if pixelPoints.count == 3 {
                        let deg = resolvedCalibration.angleDegrees(
                            vertex: pixelPoints[1],
                            ray1: pixelPoints[0],
                            ray2: pixelPoints[2]
                        )
                        effectiveMeasurements = [.angleDegrees(deg)]
                    }
                default:
                    if let m = parsedLabel.measurement {
                        effectiveMeasurements = [m]
                    }
                }
            }

            let commentText: String? = {
                guard !annotation.text.isEmpty else { return nil }
                return annotation.text
            }()

            if effectiveMeasurements.isEmpty {
                // Non-numeric annotation (e.g., arrow callout or text ROI): emit when graphicData or comment is present
                continue
            }

            for m in effectiveMeasurements {
                results.append(AnatomicalMeasurement(
                    trackingIdentifier: trackingID,
                    trackingUID: trackingUID,
                    measurementConcept: m.concept,
                    value: m.value,
                    unit: m.units,
                    finding: finding,
                    findingSite: findingSite,
                    laterality: laterality,
                    topographicalModifier: annotation.topographicalModifier,
                    comment: commentText,
                    sourceImage: imageRef,
                    graphicType: gData.isEmpty ? nil : gType,
                    graphicData: gData.isEmpty ? nil : gData,
                    segmentationSOPClassUID: matchedSegmentContext?.segmentationSOPClassUID,
                    segmentationSOPInstanceUID: matchedSegmentContext?.segmentationSOPInstanceUID,
                    referencedSegmentNumber: annotation.referencedSegmentNumber,
                    referencedSegmentationFrameNumbers: matchedSegmentContext?.matchedSegmentationFrameNumber.map { [$0] }
                ))
            }
        }

        return results
    }

    // MARK: - 2. Multi-Measurement Grouping into TID 1501 Measurement Groups

    /// Groups `[AnatomicalMeasurement]` by anatomical target into `[MeasurementGroupData]` (PS3.16 TID 1501).
    ///
    /// Measurements that share the same `(trackingIdentifier, findingSite, laterality, finding)` (or the same
    /// explicit `trackingUID` when `trackingIdentifier` and `laterality` match) are consolidated into a
    /// single TID 1501 `Measurement Group (125007, DCM)` container with multiple `NUM` children, while
    /// bilateral measurements (e.g., `Left Kidney` vs `Right Kidney`) remain in separate groups with distinct
    /// `Tracking Unique Identifier (112040, DCM)` values.
    public static func buildMeasurementGroups(
        from measurements: [AnatomicalMeasurement],
        nonMeasurementAnnotations: [DICOMAnnotation] = [],
        defaultImageReference: ImageReference? = nil,
        imageWidth: Int = 512,
        imageHeight: Int = 512
    ) -> [MeasurementGroupData] {
        struct TargetGroupKey: Hashable {
            let normalizedTrackingID: String
            let findingSiteCode: String
            let lateralityCode: String
            let findingCode: String
            let topographicalModifierCode: String
        }

        var orderedKeys: [TargetGroupKey] = []
        var groupedMeasurements: [TargetGroupKey: [AnatomicalMeasurement]] = [:]

        for m in measurements {
            let key = TargetGroupKey(
                normalizedTrackingID: m.trackingIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                findingSiteCode: m.findingSite.map { "\($0.codingSchemeDesignator):\($0.codeValue)" } ?? "",
                lateralityCode: m.laterality.map { "\($0.codingSchemeDesignator):\($0.codeValue)" } ?? "",
                findingCode: m.finding.map { "\($0.codingSchemeDesignator):\($0.codeValue)" } ?? "",
                topographicalModifierCode: m.topographicalModifier.map { "\($0.codingSchemeDesignator):\($0.codeValue)" } ?? ""
            )
            if groupedMeasurements[key] == nil {
                orderedKeys.append(key)
            }
            groupedMeasurements[key, default: []].append(m)
        }

        var resultGroups: [MeasurementGroupData] = []
        var usedTrackingUIDs = Set<String>()

        for key in orderedKeys {
            guard let items = groupedMeasurements[key], let primary = items.first else { continue }

            // Ensure distinct groups never collide on Tracking Unique Identifier (112040, DCM)
            let groupTrackingUID: String = {
                if !primary.trackingUID.isEmpty && !usedTrackingUIDs.contains(primary.trackingUID) {
                    usedTrackingUIDs.insert(primary.trackingUID)
                    return primary.trackingUID
                }
                let generated = UIDGenerator.generateUID().value
                usedTrackingUIDs.insert(generated)
                return generated
            }()

            var contents: [MeasurementGroupContent] = []
            var emittedRegionSCOORDs = Set<[Float]>()
            var emittedComments = Set<String>()

            for item in items {
                var sources: [MeasurementSource] = []
                if let gType = item.graphicType,
                   let gData = item.graphicData,
                   !gData.isEmpty,
                   let srcImg = item.sourceImage ?? defaultImageReference {
                    sources.append(.spatialCoordinates(
                        purpose: SRClinicalCatalog.sourceOfMeasurementConcept,
                        graphicType: gType,
                        graphicData: gData,
                        sourceImage: srcImg
                    ))
                } else if let gType3D = item.graphicType3D,
                          let gData3D = item.graphicData3D,
                          !gData3D.isEmpty,
                          let forUID = item.frameOfReferenceUID,
                          !forUID.isEmpty {
                    sources.append(.spatialCoordinates3D(
                        purpose: SRClinicalCatalog.sourceOfMeasurementConcept,
                        graphicType: gType3D,
                        graphicData: gData3D,
                        frameOfReferenceUID: forUID
                    ))
                } else if let srcImg = item.sourceImage ?? defaultImageReference {
                    sources.append(.image(
                        purpose: SRClinicalCatalog.sourceOfMeasurementConcept,
                        image: srcImg
                    ))
                }

                // Include DICOM Segmentation reference if associated with a segment
                if let segSOPUID = item.segmentationSOPInstanceUID,
                   !segSOPUID.isEmpty,
                   let segNum = item.referencedSegmentNumber {
                    let segClassUID = item.segmentationSOPClassUID ?? "1.2.840.10008.5.1.4.1.1.66.4"
                    let segRef = ImageReference(
                        sopReference: ReferencedSOP(sopClassUID: segClassUID, sopInstanceUID: segSOPUID),
                        frameNumbers: item.referencedSegmentationFrameNumbers,
                        segmentNumbers: [segNum]
                    )
                    let segPurpose = item.referencedSegmentationFrameNumbers != nil
                        ? CodedConcept(codeValue: "121214", scheme: .DCM, codeMeaning: "Referenced Segmentation Frame")
                        : CodedConcept(codeValue: "121191", scheme: .DCM, codeMeaning: "Referenced Segment")
                    sources.append(.image(purpose: segPurpose, image: segRef))
                }

                if !sources.isEmpty {
                    contents.append(.measurementWithContent(
                        conceptName: item.measurementConcept,
                        value: item.value,
                        units: item.unit,
                        content: MeasurementContent(sources: sources)
                    ))
                } else {
                    contents.append(.measurement(
                        conceptName: item.measurementConcept,
                        value: item.value,
                        units: item.unit
                    ))
                }

                // Also add group-level TID 1501 Row 10c/10d Image Region SCOORD if present
                if let gType = item.graphicType,
                   let gData = item.graphicData,
                   !gData.isEmpty,
                   let srcImg = item.sourceImage ?? defaultImageReference,
                   emittedRegionSCOORDs.insert(gData).inserted {
                    contents.append(.spatialCoordinatesOnImage(
                        conceptName: SRClinicalCatalog.imageRegionConcept,
                        graphicType: gType,
                        graphicData: gData,
                        sourceImage: srcImg
                    ))
                }

                if let comment = item.comment?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !comment.isEmpty,
                   emittedComments.insert(comment).inserted {
                    contents.append(.text(
                        conceptName: SRClinicalCatalog.commentConcept,
                        value: comment
                    ))
                }
            }

            resultGroups.append(MeasurementGroupData(
                trackingIdentifier: primary.trackingIdentifier,
                trackingUID: groupTrackingUID,
                activitySession: primary.activitySession,
                timePoint: primary.timePoint,
                finding: primary.finding,
                findingSite: primary.findingSite,
                laterality: primary.laterality,
                topographicalModifier: primary.topographicalModifier,
                contents: contents
            ))
        }

        // Append any non-measurement visual annotations (e.g. arrow/text callouts or freehand ROIs without numeric values)
        for (index, ann) in nonMeasurementAnnotations.enumerated() where ann.measurements.isEmpty && ann.kind != .ruler && ann.kind != .angle {
            let pixelPts = ann.points.map {
                $0.toPixel(space: ann.coordinateSpace, imageWidth: max(1, imageWidth), imageHeight: max(1, imageHeight))
            }
            let (gType, gData) = scoordGeometry(for: ann, pixelPoints: pixelPts)
            let srcImg: ImageReference? = {
                if let uid = ann.referencedSOPInstanceUID, !uid.isEmpty {
                    return ImageReference(
                        sopClassUID: ann.referencedSOPClassUID ?? defaultImageReference?.sopReference.sopClassUID ?? "1.2.840.10008.5.1.4.1.1.2",
                        sopInstanceUID: uid,
                        frameNumbers: ann.referencedFrameNumbers ?? defaultImageReference?.frameNumbers,
                        presentationStateReference: defaultImageReference?.presentationStateReference
                    )
                }
                return defaultImageReference
            }()

            var contents: [MeasurementGroupContent] = []
            if !gData.isEmpty, let srcImg {
                contents.append(.spatialCoordinatesOnImage(
                    conceptName: SRClinicalCatalog.imageRegionConcept,
                    graphicType: gType,
                    graphicData: gData,
                    sourceImage: srcImg
                ))
            }
            if !ann.text.isEmpty {
                contents.append(.text(
                    conceptName: SRClinicalCatalog.commentConcept,
                    value: ann.text
                ))
            }
            guard !contents.isEmpty else { continue }

            let trackingID = ann.trackingIdentifier
                ?? (!ann.text.isEmpty ? ann.text : "\(ann.kind.rawValue.uppercased())-\(index + 1)")
            let trackingUID = ann.trackingUID ?? UIDGenerator.generateUID().value
            resultGroups.append(MeasurementGroupData(
                trackingIdentifier: trackingID,
                trackingUID: trackingUID,
                finding: ann.finding,
                findingSite: ann.findingSite,
                laterality: ann.laterality,
                topographicalModifier: ann.topographicalModifier,
                contents: contents
            ))
        }

        return resultGroups
    }

    /// Converts `[AnatomicalMeasurement]` into TID 1501 `Measurement Group (125007, DCM)` `AnyContentItem` containers
    /// suitable for embedding inside an `Imaging Measurements (126010, DCM)` section of a Comprehensive SR.
    public static func buildMeasurementGroupContainerItems(
        from measurements: [AnatomicalMeasurement],
        nonMeasurementAnnotations: [DICOMAnnotation] = [],
        defaultImageReference: ImageReference? = nil,
        imageWidth: Int = 512,
        imageHeight: Int = 512
    ) -> [AnyContentItem] {
        let groups = buildMeasurementGroups(
            from: measurements,
            nonMeasurementAnnotations: nonMeasurementAnnotations,
            defaultImageReference: defaultImageReference,
            imageWidth: imageWidth,
            imageHeight: imageHeight
        )
        return groups.map { group in
            var groupItems: [AnyContentItem] = []

            if let activitySession = group.activitySession {
                groupItems.append(AnyContentItem(TextContentItem(
                    conceptName: MeasurementReportBuilder.activitySessionConcept,
                    textValue: activitySession,
                    relationshipType: .hasObsContext
                )))
            }

            groupItems.append(AnyContentItem(TextContentItem(
                conceptName: MeasurementReportBuilder.trackingIdentifierConcept,
                textValue: group.trackingIdentifier,
                relationshipType: .hasObsContext
            )))

            groupItems.append(AnyContentItem(UIDRefContentItem(
                conceptName: MeasurementReportBuilder.trackingUniqueIdentifierConcept,
                uidValue: group.trackingUID,
                relationshipType: .hasObsContext
            )))

            if let finding = group.finding {
                groupItems.append(AnyContentItem(CodeContentItem(
                    conceptName: MeasurementReportBuilder.findingConcept,
                    conceptCode: finding,
                    relationshipType: .contains
                )))
            }

            if let timePoint = group.timePoint {
                groupItems.append(AnyContentItem(TextContentItem(
                    conceptName: MeasurementReportBuilder.timePointConcept,
                    textValue: timePoint,
                    relationshipType: .hasObsContext
                )))
            }

            if let findingSite = group.findingSite {
                groupItems.append(MeasurementReportBuilder.findingSiteItem(
                    findingSite,
                    laterality: group.laterality,
                    topographicalModifier: group.topographicalModifier
                ))
            }

            for content in group.contents {
                groupItems.append(content.toContentItem())
            }

            return AnyContentItem(ContainerContentItem(
                conceptName: MeasurementReportBuilder.measurementGroupConcept,
                continuityOfContent: .separate,
                contentItems: groupItems,
                relationshipType: .contains
            ))
        }
    }

    // MARK: - 3. Build TID 1500 Measurement Report SRDocument

    /// Builds a DICOM PS3.16 **TID 1500 Measurement Report** (`Comprehensive SR` or `Comprehensive 3D SR`)
    /// from structured `[AnatomicalMeasurement]` and/or viewer `[DICOMAnnotation]` items.
    public static func buildTID1500MeasurementReport(
        measurements: [AnatomicalMeasurement] = [],
        annotations: [DICOMAnnotation] = [],
        narrative: ClinicalSRNarrative = ClinicalSRNarrative(),
        metadata: ClinicalSRMetadata = ClinicalSRMetadata(),
        sourceDataSet: DataSet? = nil,
        imageLibraryEntries: [ImageLibraryEntry] = [],
        presentationStateReference: ReferencedSOP? = nil,
        calibration: DICOMImageCalibration? = nil,
        imagePlane: DICOMImagePlane? = nil,
        segmentation: (segmentation: Segmentation, pixelData: Data)? = nil,
        evidenceReferences: [HierarchicalSOPReference] = []
    ) throws -> SRDocument {
        let resolvedMetadata = metadata.mergingDemographics(from: sourceDataSet)
        let imageWidth = (sourceDataSet?.uint16(for: .columns)).map(Int.init) ?? 512
        let imageHeight = (sourceDataSet?.uint16(for: .rows)).map(Int.init) ?? 512

        let defaultImageRef: ImageReference? = {
            if let firstEntry = imageLibraryEntries.first {
                return ImageReference(
                    sopClassUID: firstEntry.sopClassUID,
                    sopInstanceUID: firstEntry.sopInstanceUID,
                    frameNumbers: firstEntry.frameNumbers,
                    presentationStateReference: firstEntry.presentationStateReference ?? presentationStateReference
                )
            }
            if let ds = sourceDataSet,
               let sopUID = ds.string(for: .sopInstanceUID), !sopUID.isEmpty {
                let sopClass = ds.string(for: .sopClassUID) ?? "1.2.840.10008.5.1.4.1.1.2"
                return ImageReference(
                    sopClassUID: sopClass,
                    sopInstanceUID: sopUID,
                    presentationStateReference: presentationStateReference
                )
            }
            return nil
        }()

        let convertedFromAnnotations = anatomicalMeasurements(
            from: annotations,
            sourceDataSet: sourceDataSet,
            defaultImageReference: defaultImageRef,
            presentationStateReference: presentationStateReference,
            imageWidth: imageWidth,
            imageHeight: imageHeight,
            calibration: calibration,
            imagePlane: imagePlane,
            segmentation: segmentation
        )

        let allMeasurements = measurements + convertedFromAnnotations
        let nonNumericAnnotations = annotations.filter { $0.measurements.isEmpty && $0.kind != .ruler && $0.kind != .angle }

        var builder = MeasurementReportBuilder(validateOnBuild: true)
            .withSOPInstanceUID(resolvedMetadata.sopInstanceUID ?? UIDGenerator.generateSOPInstanceUID().value)
            .withStudyInstanceUID(resolvedMetadata.studyInstanceUID ?? UIDGenerator.generateStudyInstanceUID().value)
            .withSeriesInstanceUID(resolvedMetadata.seriesInstanceUID ?? UIDGenerator.generateSeriesInstanceUID().value)
            .withSeriesNumber(resolvedMetadata.seriesNumber)
            .withSeriesDescription(resolvedMetadata.seriesDescription)
            .withInstanceNumber(resolvedMetadata.instanceNumber)
            .withDocumentTitle(resolvedMetadata.documentTitle)
            .withCompletionFlag(resolvedMetadata.completionFlag)
            .withVerificationFlag(resolvedMetadata.verificationFlag)
            .addProcedureReported(resolvedMetadata.procedureReported)

        if let prelim = resolvedMetadata.preliminaryFlag {
            builder = builder.withPreliminaryFlag(prelim)
        }

        if let author = resolvedMetadata.authorName?.trimmingCharacters(in: .whitespacesAndNewlines), !author.isEmpty {
            builder = builder.addObserver(.person(name: author, organizationName: resolvedMetadata.authorOrganization))
        } else {
            builder = builder.addObserver(.device(
                uid: resolvedMetadata.deviceObserverUID,
                name: resolvedMetadata.deviceObserverName
            ))
        }

        if let v = resolvedMetadata.patientID { builder = builder.withPatientID(v) }
        if let v = resolvedMetadata.patientName { builder = builder.withPatientName(v) }
        if let v = resolvedMetadata.patientBirthDate { builder = builder.withPatientBirthDate(v) }
        if let v = resolvedMetadata.patientSex { builder = builder.withPatientSex(v) }
        if let v = resolvedMetadata.studyDate { builder = builder.withStudyDate(v) }
        if let v = resolvedMetadata.studyTime { builder = builder.withStudyTime(v) }
        if let v = resolvedMetadata.accessionNumber { builder = builder.withAccessionNumber(v) }
        if let v = resolvedMetadata.referringPhysicianName { builder = builder.withReferringPhysicianName(v) }
        if let v = resolvedMetadata.studyDescription { builder = builder.withStudyDescription(v) }

        // Populate Image Library (TID 1600)
        var effectiveLibraryEntries = imageLibraryEntries
        if effectiveLibraryEntries.isEmpty, let defImg = defaultImageRef {
            effectiveLibraryEntries.append(ImageLibraryEntry(
                sopClassUID: defImg.sopReference.sopClassUID,
                sopInstanceUID: defImg.sopReference.sopInstanceUID,
                frameNumbers: defImg.frameNumbers,
                presentationStateReference: defImg.presentationStateReference
            ))
        }
        // Also ensure any image referenced by a measurement is in the Image Library
        var seenLibraryImages = Set(effectiveLibraryEntries.map(\.sopInstanceUID))
        for m in allMeasurements {
            if let img = m.sourceImage, seenLibraryImages.insert(img.sopReference.sopInstanceUID).inserted {
                effectiveLibraryEntries.append(ImageLibraryEntry(
                    sopClassUID: img.sopReference.sopClassUID,
                    sopInstanceUID: img.sopReference.sopInstanceUID,
                    frameNumbers: img.frameNumbers,
                    presentationStateReference: img.presentationStateReference ?? presentationStateReference
                ))
            }
        }
        builder = builder.addImageLibraryEntries(effectiveLibraryEntries)

        // Build consolidated TID 1501 Measurement Groups
        var groups = buildMeasurementGroups(
            from: allMeasurements,
            nonMeasurementAnnotations: nonNumericAnnotations,
            defaultImageReference: defaultImageRef,
            imageWidth: imageWidth,
            imageHeight: imageHeight
        )

        // If narrative Findings or Impression text was provided alongside a TID 1500 report,
        // attach a clinical summary group or comment when requested.
        let summaryParts = [
            narrative.clinicalHistory.trimmingCharacters(in: .whitespacesAndNewlines),
            narrative.findings.trimmingCharacters(in: .whitespacesAndNewlines),
            narrative.impression.trimmingCharacters(in: .whitespacesAndNewlines),
            narrative.recommendations.trimmingCharacters(in: .whitespacesAndNewlines)
        ].filter { !$0.isEmpty }

        if !summaryParts.isEmpty {
            let summaryText = summaryParts.joined(separator: " | ")
            if groups.isEmpty {
                var contents: [MeasurementGroupContent] = [
                    .text(conceptName: SRClinicalCatalog.commentConcept, value: summaryText)
                ]
                if let defImg = defaultImageRef {
                    contents.append(.imageReference(
                        sopClassUID: defImg.sopReference.sopClassUID,
                        sopInstanceUID: defImg.sopReference.sopInstanceUID,
                        frameNumbers: defImg.frameNumbers
                    ))
                }
                groups.append(MeasurementGroupData(
                    trackingIdentifier: "Clinical Summary",
                    trackingUID: UIDGenerator.generateUID().value,
                    contents: contents
                ))
            }
        }

        for group in groups {
            builder = builder.addMeasurementGroup(group)
        }

        var doc = try builder.build()
        if !resolvedMetadata.verifyingObservers.isEmpty {
            doc = doc.withVerifyingObservers(resolvedMetadata.verifyingObservers)
        }
        if resolvedMetadata.studyID != nil || resolvedMetadata.manufacturer != nil {
            doc = doc.withPatientStudyAndEquipment(
                studyID: resolvedMetadata.studyID,
                manufacturer: resolvedMetadata.manufacturer
            )
        }
        if !evidenceReferences.isEmpty {
            doc = doc.withEvidenceReferences(evidenceReferences)
        }
        return doc
    }

    // MARK: - 4. Build Diagnostic Comprehensive SRDocument

    /// Builds a Diagnostic **Comprehensive SR** (`1.2.840.10008.5.1.4.1.1.88.33`) combining narrative sections
    /// (`Clinical History`, `Findings`, `Impression`, `Recommendations`) with structured TID 1501
    /// `Measurement Group (125007, DCM)` containers under `Imaging Measurements (126010, DCM)`.
    public static func buildComprehensiveClinicalSR(
        measurements: [AnatomicalMeasurement] = [],
        annotations: [DICOMAnnotation] = [],
        narrative: ClinicalSRNarrative = ClinicalSRNarrative(),
        metadata: ClinicalSRMetadata = ClinicalSRMetadata(
            documentTitle: CodedConcept(codeValue: "18748-4", scheme: .LOINC, codeMeaning: "Diagnostic Imaging Report")
        ),
        sourceDataSet: DataSet? = nil,
        defaultImageReference: ImageReference? = nil,
        presentationStateReference: ReferencedSOP? = nil,
        calibration: DICOMImageCalibration? = nil,
        imagePlane: DICOMImagePlane? = nil,
        segmentation: (segmentation: Segmentation, pixelData: Data)? = nil,
        evidenceReferences: [HierarchicalSOPReference] = []
    ) throws -> SRDocument {
        let resolvedMetadata = metadata.mergingDemographics(from: sourceDataSet)
        let imageWidth = (sourceDataSet?.uint16(for: .columns)).map(Int.init) ?? 512
        let imageHeight = (sourceDataSet?.uint16(for: .rows)).map(Int.init) ?? 512

        let effectiveDefaultImage: ImageReference? = {
            if let defaultImageReference { return defaultImageReference }
            if let ds = sourceDataSet,
               let sopUID = ds.string(for: .sopInstanceUID), !sopUID.isEmpty {
                let sopClass = ds.string(for: .sopClassUID) ?? "1.2.840.10008.5.1.4.1.1.2"
                return ImageReference(
                    sopClassUID: sopClass,
                    sopInstanceUID: sopUID,
                    presentationStateReference: presentationStateReference
                )
            }
            return nil
        }()

        let convertedFromAnnotations = anatomicalMeasurements(
            from: annotations,
            sourceDataSet: sourceDataSet,
            defaultImageReference: effectiveDefaultImage,
            presentationStateReference: presentationStateReference,
            imageWidth: imageWidth,
            imageHeight: imageHeight,
            calibration: calibration,
            imagePlane: imagePlane,
            segmentation: segmentation
        )

        let allMeasurements = measurements + convertedFromAnnotations
        let nonNumericAnnotations = annotations.filter { $0.measurements.isEmpty && $0.kind != .ruler && $0.kind != .angle }

        var builder = ComprehensiveSRBuilder(validateOnBuild: true)
            .withSOPInstanceUID(resolvedMetadata.sopInstanceUID ?? UIDGenerator.generateSOPInstanceUID().value)
            .withStudyInstanceUID(resolvedMetadata.studyInstanceUID ?? UIDGenerator.generateStudyInstanceUID().value)
            .withSeriesInstanceUID(resolvedMetadata.seriesInstanceUID ?? UIDGenerator.generateSeriesInstanceUID().value)
            .withSeriesNumber(resolvedMetadata.seriesNumber)
            .withSeriesDescription(resolvedMetadata.seriesDescription)
            .withInstanceNumber(resolvedMetadata.instanceNumber)
            .withDocumentTitle(resolvedMetadata.documentTitle)
            .withCompletionFlag(resolvedMetadata.completionFlag)
            .withVerificationFlag(resolvedMetadata.verificationFlag)

        if let prelim = resolvedMetadata.preliminaryFlag {
            builder = builder.withPreliminaryFlag(prelim)
        }

        if let v = resolvedMetadata.patientID { builder = builder.withPatientID(v) }
        if let v = resolvedMetadata.patientName { builder = builder.withPatientName(v) }
        if let v = resolvedMetadata.patientBirthDate { builder = builder.withPatientBirthDate(v) }
        if let v = resolvedMetadata.patientSex { builder = builder.withPatientSex(v) }
        if let v = resolvedMetadata.studyDate { builder = builder.withStudyDate(v) }
        if let v = resolvedMetadata.studyTime { builder = builder.withStudyTime(v) }
        if let v = resolvedMetadata.accessionNumber { builder = builder.withAccessionNumber(v) }
        if let v = resolvedMetadata.referringPhysicianName { builder = builder.withReferringPhysicianName(v) }
        if let v = resolvedMetadata.studyDescription { builder = builder.withStudyDescription(v) }

        if let author = resolvedMetadata.authorName?.trimmingCharacters(in: .whitespacesAndNewlines), !author.isEmpty {
            builder = builder.addItem(AnyContentItem(PersonNameContentItem(
                conceptName: SRClinicalCatalog.personObserverNameConcept,
                personName: author,
                relationshipType: .hasObsContext
            )))
        }

        func appendSection(heading: CodedConcept, text: String) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let textNode = AnyContentItem(TextContentItem(
                conceptName: heading,
                textValue: trimmed,
                relationshipType: .contains
            ))
            builder = builder.addItem(AnyContentItem(ContainerContentItem(
                conceptName: heading,
                continuityOfContent: .separate,
                contentItems: [textNode],
                relationshipType: .contains
            )))
        }

        appendSection(heading: SRClinicalCatalog.sectionHeadingConcept(for: "History"), text: narrative.clinicalHistory)
        appendSection(heading: SRClinicalCatalog.sectionHeadingConcept(for: "Findings"), text: narrative.findings)
        appendSection(heading: SRClinicalCatalog.sectionHeadingConcept(for: "Impressions"), text: narrative.impression)
        appendSection(heading: SRClinicalCatalog.sectionHeadingConcept(for: "Recommendations"), text: narrative.recommendations)

        for extra in narrative.additionalSections {
            appendSection(heading: extra.heading, text: extra.text)
        }

        // Embed TID 1501 Measurement Groups under Imaging Measurements (126010, DCM)
        var measurementChildren = buildMeasurementGroupContainerItems(
            from: allMeasurements,
            nonMeasurementAnnotations: nonNumericAnnotations,
            defaultImageReference: effectiveDefaultImage,
            imageWidth: imageWidth,
            imageHeight: imageHeight
        )

        if let defImg = effectiveDefaultImage {
            measurementChildren.append(AnyContentItem(ImageContentItem(
                conceptName: SRClinicalCatalog.imageReferenceConcept,
                imageReference: defImg,
                relationshipType: .contains
            )))
        }

        if !measurementChildren.isEmpty {
            builder = builder.addItem(AnyContentItem(ContainerContentItem(
                conceptName: SRClinicalCatalog.imagingMeasurementsConcept,
                continuityOfContent: .separate,
                contentItems: measurementChildren,
                relationshipType: .contains
            )))
        }

        var doc = try builder.build()
        if !resolvedMetadata.verifyingObservers.isEmpty {
            doc = doc.withVerifyingObservers(resolvedMetadata.verifyingObservers)
        }
        if resolvedMetadata.studyID != nil || resolvedMetadata.manufacturer != nil {
            doc = doc.withPatientStudyAndEquipment(
                studyID: resolvedMetadata.studyID,
                manufacturer: resolvedMetadata.manufacturer
            )
        }
        if !evidenceReferences.isEmpty {
            doc = doc.withEvidenceReferences(evidenceReferences)
        }
        return doc
    }

    // MARK: - Private Geometry Helpers

    private static func scoordGeometry(
        for annotation: DICOMAnnotation,
        pixelPoints: [(column: Double, row: Double)]
    ) -> (GraphicType, [Float]) {
        guard !pixelPoints.isEmpty else { return (.point, []) }
        switch annotation.kind {
        case .point, .crosshair, .text:
            let p = pixelPoints[0]
            return (.point, [Float(p.column), Float(p.row)])
        case .arrow, .annotation, .ruler:
            guard pixelPoints.count >= 2 else {
                let p = pixelPoints[0]
                return (.point, [Float(p.column), Float(p.row)])
            }
            return (.polyline, [
                Float(pixelPoints[0].column), Float(pixelPoints[0].row),
                Float(pixelPoints[1].column), Float(pixelPoints[1].row)
            ])
        case .angle, .polyline:
            return (.polyline, pixelPoints.flatMap { [Float($0.column), Float($0.row)] })
        case .rectangle:
            guard pixelPoints.count >= 2 else { return (.point, []) }
            let minCol = Float(min(pixelPoints[0].column, pixelPoints[1].column))
            let maxCol = Float(max(pixelPoints[0].column, pixelPoints[1].column))
            let minRow = Float(min(pixelPoints[0].row, pixelPoints[1].row))
            let maxRow = Float(max(pixelPoints[0].row, pixelPoints[1].row))
            return (.polyline, [
                minCol, minRow,
                maxCol, minRow,
                maxCol, maxRow,
                minCol, maxRow,
                minCol, minRow
            ])
        case .circle:
            guard pixelPoints.count >= 2 else { return (.point, []) }
            return (.circle, [
                Float(pixelPoints[0].column), Float(pixelPoints[0].row),
                Float(pixelPoints[1].column), Float(pixelPoints[1].row)
            ])
        case .ellipse:
            if pixelPoints.count >= 4 {
                return (.ellipse, pixelPoints.prefix(4).flatMap { [Float($0.column), Float($0.row)] })
            } else if pixelPoints.count >= 2 {
                let minCol = min(pixelPoints[0].column, pixelPoints[1].column)
                let maxCol = max(pixelPoints[0].column, pixelPoints[1].column)
                let minRow = min(pixelPoints[0].row, pixelPoints[1].row)
                let maxRow = max(pixelPoints[0].row, pixelPoints[1].row)
                let midCol = (minCol + maxCol) / 2.0
                let midRow = (minRow + maxRow) / 2.0
                let floats: [Double]
                if (maxCol - minCol) >= (maxRow - minRow) {
                    floats = [minCol, midRow, maxCol, midRow, midCol, minRow, midCol, maxRow]
                } else {
                    floats = [midCol, minRow, midCol, maxRow, minCol, midRow, maxCol, midRow]
                }
                return (.ellipse, floats.map(Float.init))
            }
            return (.point, [])
        }
    }
}
