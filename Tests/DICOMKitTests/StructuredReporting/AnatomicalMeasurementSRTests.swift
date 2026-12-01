//
// AnatomicalMeasurementSRTests.swift
// DICOMKitTests
//
// End-to-end verification of anatomical measurement identification, bilateral organ
// disambiguation, multi-measurement grouping, Enhanced Multi-Frame calibration,
// LPS patient-coordinate laterality, DICOM Segmentation spatial association, and
// PS3.16 TID 1500 / TID 1501 / TID 300 / TID 320 Structured Report generation.
//

import Testing
import Foundation
import DICOMCore
@testable import DICOMKit

@Suite("Anatomical Measurement Identification & SR Generation Tests")
struct AnatomicalMeasurementSRTests {

    private static let studyUID = "1.2.840.113619.2.55.3.20261124.100"
    private static let seriesUID = "1.2.840.113619.2.55.3.20261124.101"
    private static let imageSOPUID = "1.2.840.113619.2.55.3.20261124.102"
    private static let ctSOPClassUID = "1.2.840.10008.5.1.4.1.1.2"

    private func makeAbdominalCTDataSet() -> DataSet {
        var ds = DataSet()
        ds.setString(Self.ctSOPClassUID, for: .sopClassUID, vr: .UI)
        ds.setString(Self.imageSOPUID, for: .sopInstanceUID, vr: .UI)
        ds.setString(Self.studyUID, for: .studyInstanceUID, vr: .UI)
        ds.setString(Self.seriesUID, for: .seriesInstanceUID, vr: .UI)
        ds.setString("PAT-ANAT-001", for: .patientID, vr: .LO)
        ds.setString("KUMAR^ANANYA", for: .patientName, vr: .PN)
        ds.setString("19800415", for: .patientBirthDate, vr: .DA)
        ds.setString("F", for: .patientSex, vr: .CS)
        ds.setString("20261124", for: .studyDate, vr: .DA)
        ds.setString("101500", for: .studyTime, vr: .TM)
        ds.setString("ACC-2026-88", for: .accessionNumber, vr: .SH)
        ds.setString("CT", for: .modality, vr: .CS)
        ds.setString("ABDOMEN", for: .bodyPartExamined, vr: .CS)
        ds[.rows] = DataElement.uint16(tag: .rows, value: 512)
        ds[.columns] = DataElement.uint16(tag: .columns, value: 512)
        // 0.5 mm row spacing, 0.5 mm col spacing
        ds.setString("0.5\\0.5", for: .pixelSpacing, vr: .DS)
        // Origin at (-128, -128, 0) so column 256 is X = 0 mm:
        // Columns < 256 have X < 0 (Patient Right), Columns > 256 have X > 0 (Patient Left)
        ds.setString("-128.0\\-128.0\\0.0", for: .imagePositionPatient, vr: .DS)
        ds.setString("1.0\\0.0\\0.0\\0.0\\1.0\\0.0", for: .imageOrientationPatient, vr: .DS)
        ds.setString("1.2.840.113619.2.55.3.20261124.999", for: .frameOfReferenceUID, vr: .UI)
        return ds
    }

    // MARK: - 1. Canonical Four Clinical Examples & Bilateral Disambiguation

    @Test("Generates TID 1500 SR with Left Kidney Length (86.4 mm), Right Kidney Length (91.2 mm), Liver Lesion Diameter (24.0 mm), and Aortic Diameter (18.0 mm)")
    func testCanonicalAnatomicalMeasurementsRoundTripAndValidation() throws {
        let ctDS = makeAbdominalCTDataSet()
        let imgRef = ImageReference(sopClassUID: Self.ctSOPClassUID, sopInstanceUID: Self.imageSOPUID)

        let measurements: [AnatomicalMeasurement] = [
            .leftKidneyLength(86.4, sourceImage: imgRef, graphicData: [320, 180, 320, 352.8]),
            .rightKidneyLength(91.2, sourceImage: imgRef, graphicData: [160, 175, 160, 357.4]),
            .liverLesionDiameter(24.0, sourceImage: imgRef, graphicData: [140, 120, 188, 120]),
            .aorticDiameter(18.0, sourceImage: imgRef, graphicData: [256, 240, 256, 276])
        ]

        let srDoc = try SharedClinicalSRGenerator.buildTID1500MeasurementReport(
            measurements: measurements,
            sourceDataSet: ctDS
        )

        // Serialize to DICOM Part 10 and validate at Level 3
        let serializedDS = try SRDocumentSerializer().serialize(document: srDoc)
        let dicomBytes = try DICOMFile.create(
            dataSet: serializedDS,
            sopClassUID: srDoc.sopClassUID,
            sopInstanceUID: srDoc.sopInstanceUID
        ).write()

        let part10Validation = try DICOMValidator(level: 3, iod: nil, force: false)
            .validate(data: dicomBytes, filePath: "anatomical_tid1500.dcm")
        #expect(part10Validation.errors.isEmpty, "Unexpected Part 10 validation errors: \(part10Validation.errors)")

        // Parse back from serialized Part 10 dataset
        let parsedDoc = try SRDocumentParser().parse(dataSet: serializedDS)

        // Validate against PS3.16 TID 1500 template validator in strict mode
        let templateValidation = TemplateValidator(mode: .strict)
            .validate([AnyContentItem(parsedDoc.rootContent)], against: .measurementReport)
        #expect(templateValidation.isCompliant)

        // Extract via MeasurementReport.extract(from:)
        let report = try MeasurementReport.extract(from: parsedDoc)
        #expect(report.measurementGroups.count == 4)

        let gLeftKidney = try #require(report.measurementGroups.first { $0.trackingIdentifier == "Left Kidney" })
        let gRightKidney = try #require(report.measurementGroups.first { $0.trackingIdentifier == "Right Kidney" })
        let gLiverLesion = try #require(report.measurementGroups.first { $0.trackingIdentifier == "Liver Lesion" })
        let gAorta = try #require(report.measurementGroups.first { $0.trackingIdentifier == "Aorta" })

        // Distinct Tracking Unique Identifiers for bilateral kidneys
        #expect(gLeftKidney.trackingUID != nil)
        #expect(gRightKidney.trackingUID != nil)
        #expect(gLeftKidney.trackingUID != gRightKidney.trackingUID)

        // 1. Left Kidney Length: 86.4 mm
        #expect(gLeftKidney.findingSite == CodedConcept(codeValue: "64033007", scheme: .SCT, codeMeaning: "Kidney"))
        #expect(gLeftKidney.laterality == CodedConcept(codeValue: "7771000", scheme: .SCT, codeMeaning: "Left"))
        #expect(gLeftKidney.measurements.count == 1)
        #expect(gLeftKidney.measurements[0].conceptName == CodedConcept(codeValue: "410668003", scheme: .SCT, codeMeaning: "Length"))
        #expect(abs(gLeftKidney.measurements[0].value - 86.4) < 1e-4)
        #expect(gLeftKidney.measurements[0].unitConcept?.codeValue == "mm")

        // 2. Right Kidney Length: 91.2 mm
        #expect(gRightKidney.findingSite == CodedConcept(codeValue: "64033007", scheme: .SCT, codeMeaning: "Kidney"))
        #expect(gRightKidney.laterality == CodedConcept(codeValue: "24028007", scheme: .SCT, codeMeaning: "Right"))
        #expect(gRightKidney.measurements.count == 1)
        #expect(gRightKidney.measurements[0].conceptName == CodedConcept(codeValue: "410668003", scheme: .SCT, codeMeaning: "Length"))
        #expect(abs(gRightKidney.measurements[0].value - 91.2) < 1e-4)
        #expect(gRightKidney.measurements[0].unitConcept?.codeValue == "mm")

        // 3. Liver Lesion Diameter: 24.0 mm
        #expect(gLiverLesion.findingType == CodedConcept(codeValue: "52988006", scheme: .SCT, codeMeaning: "Lesion"))
        #expect(gLiverLesion.findingSite == CodedConcept(codeValue: "10200004", scheme: .SCT, codeMeaning: "Liver"))
        #expect(gLiverLesion.laterality == nil)
        #expect(gLiverLesion.measurements.count == 1)
        #expect(gLiverLesion.measurements[0].conceptName == CodedConcept(codeValue: "81827009", scheme: .SCT, codeMeaning: "Diameter"))
        #expect(abs(gLiverLesion.measurements[0].value - 24.0) < 1e-4)

        // 4. Aortic Diameter: 18.0 mm
        #expect(gAorta.findingSite == CodedConcept(codeValue: "15825003", scheme: .SCT, codeMeaning: "Aorta"))
        #expect(gAorta.laterality == nil)
        #expect(gAorta.measurements.count == 1)
        #expect(gAorta.measurements[0].conceptName == CodedConcept(codeValue: "81827009", scheme: .SCT, codeMeaning: "Diameter"))
        #expect(abs(gAorta.measurements[0].value - 18.0) < 1e-4)

        // Verify MeasurementExtractor (Bug #5 fix) also extracts anatomicalLocation, laterality, and finding
        let extractor = MeasurementExtractor()
        let extractedGroups = extractor.extractMeasurementGroups(from: parsedDoc)
        #expect(extractedGroups.count == 4)
        let extLeft = try #require(extractedGroups.first { $0.trackingIdentifier == "Left Kidney" })
        #expect(extLeft.anatomicalLocation?.codeValue == "64033007")
        #expect(extLeft.laterality?.codeValue == "7771000")
        let extLiver = try #require(extractedGroups.first { $0.trackingIdentifier == "Liver Lesion" })
        #expect(extLiver.anatomicalLocation?.codeValue == "10200004")
        #expect(extLiver.finding?.codeValue == "52988006")

        let byLocation = extractor.groupByLocation(from: parsedDoc)
        #expect(byLocation[SNOMEDCode.kidney.concept]?.count == 2)
        #expect(byLocation[SNOMEDCode.liver.concept]?.count == 1)
        #expect(byLocation[SNOMEDCode.aorta.concept]?.count == 1)
    }

    // MARK: - 2. Multi-Measurement Grouping of Same Anatomical Target

    @Test("Consolidates multiple measurements of the same anatomical target (Left Kidney Length + Width) into a single TID 1501 Measurement Group")
    func testMultiMeasurementConsolidationUnderSameTarget() throws {
        let ctDS = makeAbdominalCTDataSet()
        let imgRef = ImageReference(sopClassUID: Self.ctSOPClassUID, sopInstanceUID: Self.imageSOPUID)

        let measurements: [AnatomicalMeasurement] = [
            .leftKidneyLength(86.4, sourceImage: imgRef),
            AnatomicalMeasurement(
                trackingIdentifier: "Left Kidney",
                measurementConcept: SNOMEDCode.width.concept,
                value: 45.1,
                unit: SRClinicalCatalog.ucumMillimeter,
                findingSite: SNOMEDCode.kidney.concept,
                laterality: SNOMEDCode.left.concept,
                sourceImage: imgRef
            ),
            .rightKidneyLength(91.2, sourceImage: imgRef)
        ]

        let srDoc = try SharedClinicalSRGenerator.buildTID1500MeasurementReport(
            measurements: measurements,
            sourceDataSet: ctDS
        )
        let report = try MeasurementReport.extract(from: srDoc)

        // Left Kidney Length and Width are grouped into 1 group; Right Kidney is a 2nd group
        #expect(report.measurementGroups.count == 2)
        let leftGroup = try #require(report.measurementGroups.first { $0.trackingIdentifier == "Left Kidney" })
        #expect(leftGroup.measurements.count == 2)
        #expect(leftGroup.measurements[0].conceptName == SNOMEDCode.length.concept)
        #expect(abs(leftGroup.measurements[0].value - 86.4) < 1e-4)
        #expect(leftGroup.measurements[1].conceptName == SNOMEDCode.width.concept)
        #expect(abs(leftGroup.measurements[1].value - 45.1) < 1e-4)
    }

    // MARK: - 3. Bug #2 & #6 Verification: Calibrated GSPS Ruler, Multi-Frame Functional Groups & LPS Laterality

    @Test("DICOMImageCalibration and DICOMImagePlane resolve Per-Frame Functional Groups and compute LPS patient laterality")
    func testEnhancedMultiFrameCalibrationAndLPSLaterality() throws {
        var mfDS = DataSet()
        mfDS.setString("1.2.840.10008.5.1.4.1.1.2.1", for: .sopClassUID, vr: .UI) // Enhanced CT
        mfDS.setString(Self.imageSOPUID, for: .sopInstanceUID, vr: .UI)
        mfDS[.rows] = DataElement.uint16(tag: .rows, value: 512)
        mfDS[.columns] = DataElement.uint16(tag: .columns, value: 512)

        // Build Per-Frame Functional Group with PixelMeasuresSequence (0.8\0.4 mm), PlanePositionSequence, PlaneOrientationSequence
        let pmItem = SequenceItem(elements: [
            .string(tag: .pixelSpacing, vr: .DS, value: "0.8\\0.4"),
            .string(tag: .sliceThickness, vr: .DS, value: "1.5")
        ])
        let posItem = SequenceItem(elements: [
            .string(tag: .imagePositionPatient, vr: .DS, value: "-102.4\\-204.8\\10.0")
        ])
        let orientItem = SequenceItem(elements: [
            .string(tag: .imageOrientationPatient, vr: .DS, value: "1.0\\0.0\\0.0\\0.0\\1.0\\0.0")
        ])
        let frameGroup = SequenceItem(elements: [
            DataElement(tag: .pixelMeasuresSequence, vr: .SQ, length: 0xFFFFFFFF, valueData: Data(), sequenceItems: [pmItem]),
            DataElement(tag: .planePositionSequence, vr: .SQ, length: 0xFFFFFFFF, valueData: Data(), sequenceItems: [posItem]),
            DataElement(tag: .planeOrientationSequence, vr: .SQ, length: 0xFFFFFFFF, valueData: Data(), sequenceItems: [orientItem])
        ])
        mfDS.setSequence([frameGroup], for: .perFrameFunctionalGroupsSequence)

        let cal = DICOMImageCalibration(from: mfDS, frameIndex: 0)
        #expect(cal.isCalibrated)
        #expect(cal.source == .perFramePixelMeasures)
        #expect(abs(cal.rowSpacingMM - 0.8) < 1e-6)
        #expect(abs(cal.columnSpacingMM - 0.4) < 1e-6)
        #expect(abs((cal.sliceThicknessMM ?? 0) - 1.5) < 1e-6)

        // Distance across 100 columns (= 40 mm) and 0 rows
        let distMM = try #require(cal.distanceMM(fromColumn: 100, row: 100, toColumn: 200, row: 100))
        #expect(abs(distMM - 40.0) < 1e-4)

        let plane = try #require(DICOMImagePlane(from: mfDS, frameIndex: 0))
        // Column 100 -> X = -102.4 + 100 * 0.4 = -62.4 mm (Patient Right)
        let rightLat = plane.suggestedLaterality(forPoints: [(column: 100, row: 256)])
        #expect(rightLat == SNOMEDCode.right.concept)
        // Column 400 -> X = -102.4 + 400 * 0.4 = +57.6 mm (Patient Left)
        let leftLat = plane.suggestedLaterality(forPoints: [(column: 400, row: 256)])
        #expect(leftLat == SNOMEDCode.left.concept)
    }

    @Test("GSPS Ruler with distance text converts to calibrated NUM item and does not misuse formatted distance as Tracking Identifier (Bug #2)")
    func testGSPSRulerToSRCalibrationAndTrackingIdentifier() throws {
        let ctDS = makeAbdominalCTDataSet() // 0.5 mm x 0.5 mm pixel spacing
        let cal = DICOMImageCalibration(from: ctDS)
        let plane = DICOMImagePlane(from: ctDS)

        // Create a GSPS compound RULER of 172.8 pixels (= 86.4 mm at 0.5 mm/px) with companion text "86.4 mm"
        let refImg = ReferencedImage(sopClassUID: Self.ctSOPClassUID, sopInstanceUID: Self.imageSOPUID)
        let compound = CompoundGraphic(
            instanceID: 1,
            type: .ruler,
            units: .pixel,
            data: [320.0, 100.0, 320.0, 272.8]
        )
        let companionText = TextObject(
            text: "86.4 mm",
            boundingBoxTopLeft: (column: 325.0, row: 180.0),
            boundingBoxBottomRight: (column: 390.0, row: 200.0),
            boundingBoxUnits: .pixel,
            compoundGraphicInstanceID: 1
        )
        let graphicAnnotation = GraphicAnnotation(
            layer: "MEASUREMENTS",
            referencedImages: [refImg],
            graphicObjects: [],
            textObjects: [companionText],
            compoundGraphics: [compound]
        )
        let layer = GraphicLayer(name: "MEASUREMENTS", order: 1)

        let extractedAnnotations = DICOMAnnotationConverter.annotations(
            from: [graphicAnnotation],
            layers: [layer],
            imageWidth: 512,
            imageHeight: 512,
            targetCoordinateSpace: .pixel,
            calibration: cal
        )
        #expect(extractedAnnotations.count == 1)
        let rulerAnn = extractedAnnotations[0]
        #expect(rulerAnn.kind == .ruler)
        #expect(rulerAnn.measurements.count == 1)
        #expect(abs(rulerAnn.measurements[0].value - 86.4) < 0.01)
        #expect(rulerAnn.measurements[0].units.codeValue == "mm")
        #expect(rulerAnn.trackingIdentifier == nil, "Formatted distance string '86.4 mm' must not be parsed as Tracking Identifier")

        let patient = PresentationStatePatientContext(
            patientName: "KUMAR^ANANYA",
            patientID: "PAT-ANAT-001",
            studyInstanceUID: Self.studyUID
        )
        let srDoc = try PresentationStateSRBridge.buildMeasurementReport(
            annotations: extractedAnnotations,
            patient: patient,
            imageWidth: 512,
            imageHeight: 512,
            calibration: cal,
            imagePlane: plane
        )
        let report = try MeasurementReport.extract(from: srDoc)
        #expect(report.measurementGroups.count == 1)
        #expect(report.measurementGroups[0].trackingIdentifier == "RULER-1")
        #expect(report.measurementGroups[0].measurements.count == 1)
        #expect(abs(report.measurementGroups[0].measurements[0].value - 86.4) < 0.01)
    }

    // MARK: - 4. Bug #4 & Bug #7 Verification: MeasurementReportBuilder Overload & DICOM Segmentation Bridge

    @Test("MeasurementReportBuilder @MeasurementGroupContentBuilder overload accepts laterality, topographicalModifier, activitySession, and timePoint (Bug #4)")
    func testMeasurementReportBuilderClosureOverloadWithLaterality() throws {
        let doc = try MeasurementReportBuilder(validateOnBuild: true)
            .withImagingMeasurementReportTitle()
            .addObserver(.person(name: "SHARMA^PRIYA"))
            .addProcedureReported(CodedConcept(codeValue: "363679005", scheme: .SCT, codeMeaning: "Imaging procedure"))
            .addMeasurementGroup(
                trackingIdentifier: "Left Kidney",
                trackingUID: "1.2.840.113619.2.55.3.20261124.500",
                activitySession: "Session 1",
                timePoint: "Baseline",
                findingSite: SNOMEDCode.kidney.concept,
                laterality: SNOMEDCode.left.concept
            ) {
                MeasurementGroupContentHelper.lengthMM(value: 86.4)
                MeasurementGroupContentHelper.widthMM(value: 45.1)
            }
            .build()

        let report = try MeasurementReport.extract(from: doc)
        #expect(report.measurementGroups.count == 1)
        let group = report.measurementGroups[0]
        #expect(group.trackingIdentifier == "Left Kidney")
        #expect(group.findingSite == SNOMEDCode.kidney.concept)
        #expect(group.laterality == SNOMEDCode.left.concept)
        #expect(group.measurements.count == 2)
    }

    @Test("SegmentationBuilder nests AnatomicRegionModifierSequence and SegmentedPropertyTypeModifierCodeSequence and SegmentationSRBridge associates drawn measurements with segments (Bug #7)")
    func testSegmentationNestedModifiersAndSpatialMeasurementAssociation() throws {
        let rows = 16
        let columns = 16
        let totalPixels = rows * columns

        // Segment 1 (Left Kidney): occupies columns 10..14, rows 4..12
        var leftKidneyMask = [UInt8](repeating: 0, count: totalPixels)
        for r in 4...12 {
            for c in 10...14 {
                leftKidneyMask[r * columns + c] = 1
            }
        }

        // Segment 2 (Liver Lesion): occupies columns 2..6, rows 2..6
        var liverLesionMask = [UInt8](repeating: 0, count: totalPixels)
        for r in 2...6 {
            for c in 2...6 {
                liverLesionMask[r * columns + c] = 1
            }
        }

        let segBuilder = SegmentationBuilder(
            rows: rows,
            columns: columns,
            segmentationType: .binary,
            studyInstanceUID: Self.studyUID,
            seriesInstanceUID: "1.2.840.113619.2.55.3.20261124.600"
        )
        .setContentLabel("ABDOMEN_SEG")
        .setPixelMeasures(PixelMeasures(pixelSpacing: [0.5, 0.5], sliceThickness: 1.0))

        try segBuilder.addBinarySegment(
            number: 1,
            label: "Left Kidney",
            mask: leftKidneyMask,
            category: CodedConcept(codeValue: "123037004", scheme: .SCT, codeMeaning: "Anatomical Structure"),
            type: SNOMEDCode.kidney.concept,
            typeModifier: SNOMEDCode.left.concept,
            anatomicRegion: SNOMEDCode.kidney.concept,
            anatomicRegionModifier: SNOMEDCode.left.concept,
            trackingID: "Left Kidney",
            trackingUID: "1.2.840.113619.2.55.3.20261124.601"
        )

        try segBuilder.addBinarySegment(
            number: 2,
            label: "Liver Lesion",
            mask: liverLesionMask,
            category: CodedConcept(codeValue: "49755003", scheme: .SCT, codeMeaning: "Morphologically Altered Structure"),
            type: SNOMEDCode.lesion.concept,
            anatomicRegion: SNOMEDCode.liver.concept,
            trackingID: "Liver Lesion",
            trackingUID: "1.2.840.113619.2.55.3.20261124.602"
        )

        let (segmentation, pixelData) = try segBuilder.build()
        let segDataSet = try segmentation.buildDataSet(pixelData: pixelData)

        // Verify PS3.3 Table 10-5 & Table C.8.20-4 nesting in serialized DataSet
        let segSeq = try #require(segDataSet.sequence(for: .segmentSequence))
        #expect(segSeq.count == 2)
        let seg1Item = segSeq[0]
        #expect(seg1Item[.anatomicRegionModifierSequence] == nil, "AnatomicRegionModifierSequence must be nested inside AnatomicRegionSequence item, not at top level")
        let anatRegItem = try #require(seg1Item[.anatomicRegionSequence]?.sequenceItems?.first)
        #expect(anatRegItem[.anatomicRegionModifierSequence]?.sequenceItems?.first?.string(for: .codeValue) == "7771000")
        let propTypeItem = try #require(seg1Item[.segmentedPropertyTypeCodeSequence]?.sequenceItems?.first)
        #expect(propTypeItem[.segmentedPropertyTypeModifierCodeSequence]?.sequenceItems?.first?.string(for: .codeValue) == "7771000")

        // Round-trip through SegmentationParser
        let parsedSeg = try SegmentationParser.parse(from: segDataSet)
        #expect(parsedSeg.segments.count == 2)
        #expect(parsedSeg.segments[0].typeModifier == SNOMEDCode.left.concept)
        #expect(parsedSeg.segments[0].anatomicRegionModifier == SNOMEDCode.left.concept)

        // Draw an unlabeled ruler across Segment 1 (Left Kidney: col 12, row 4 -> col 12, row 12 = 8 px = 4.0 mm)
        // and an unlabeled ruler across Segment 2 (Liver Lesion: col 2, row 4 -> col 6, row 4 = 4 px = 2.0 mm)
        var ctDS = makeAbdominalCTDataSet()
        ctDS[.rows] = DataElement.uint16(tag: .rows, value: UInt16(rows))
        ctDS[.columns] = DataElement.uint16(tag: .columns, value: UInt16(columns))

        let kidneyRuler = DICOMAnnotation(
            kind: .ruler,
            coordinateSpace: .pixel,
            points: [DICOMAnnotationPoint(x: 12, y: 4), DICOMAnnotationPoint(x: 12, y: 12)],
            referencedSOPClassUID: Self.ctSOPClassUID,
            referencedSOPInstanceUID: Self.imageSOPUID
        )
        let lesionRuler = DICOMAnnotation(
            kind: .ruler,
            coordinateSpace: .pixel,
            points: [DICOMAnnotationPoint(x: 2, y: 4), DICOMAnnotationPoint(x: 6, y: 4)],
            referencedSOPClassUID: Self.ctSOPClassUID,
            referencedSOPInstanceUID: Self.imageSOPUID
        )

        let srDoc = try SharedClinicalSRGenerator.buildTID1500MeasurementReport(
            annotations: [kidneyRuler, lesionRuler],
            sourceDataSet: ctDS,
            segmentation: (parsedSeg, pixelData)
        )

        let report = try MeasurementReport.extract(from: srDoc)
        #expect(report.measurementGroups.count == 2)

        let gKidney = try #require(report.measurementGroups.first { $0.trackingIdentifier == "Left Kidney" })
        #expect(gKidney.trackingUID == "1.2.840.113619.2.55.3.20261124.601")
        #expect(gKidney.findingSite == SNOMEDCode.kidney.concept)
        #expect(gKidney.laterality == SNOMEDCode.left.concept)
        #expect(abs(gKidney.measurements[0].value - 4.0) < 1e-4)

        let gLesion = try #require(report.measurementGroups.first { $0.trackingIdentifier == "Liver Lesion" })
        #expect(gLesion.trackingUID == "1.2.840.113619.2.55.3.20261124.602")
        #expect(gLesion.findingType == SNOMEDCode.lesion.concept)
        #expect(gLesion.findingSite == SNOMEDCode.liver.concept)
        #expect(abs(gLesion.measurements[0].value - 2.0) < 1e-4)
    }
}
