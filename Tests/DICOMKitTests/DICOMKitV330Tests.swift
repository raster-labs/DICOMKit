import XCTest
@testable import DICOMKit
import DICOMCore

final class DICOMKitV330Tests: XCTestCase {

    // MARK: - Waveform Presentation State

    func testWaveformPresentationStateRoundTrip() throws {
        let state = WaveformPresentationState(
            sopInstanceUID: "1.2.826.0.1.3680043.8.498.999999.1",
            sopClassUID: .waveformPresentationStateStorage,
            instanceNumber: 7,
            presentationLabel: "ECG_STANDARD",
            presentationDescription: "12-Lead 25 mm/s Display",
            presentationCreationDate: DICOMDate(year: 2026, month: 12, day: 4),
            presentationCreationTime: DICOMTime(hour: 10, minute: 30, second: 0),
            presentationCreatorsName: DICOMPersonName.parse("Doe^Jane"),
            referencedSeries: [
                ReferencedSeries(
                    seriesInstanceUID: "1.2.826.0.1.3680043.8.498.100",
                    referencedImages: [
                        ReferencedImage(
                            sopClassUID: "1.2.840.10008.5.1.4.1.1.9.1.1",
                            sopInstanceUID: "1.2.826.0.1.3680043.8.498.101"
                        )
                    ]
                )
            ],
            waveformDataDisplayScale: 25.0,
            presentationGroups: [
                WaveformPresentationGroup(
                    presentationGroupNumber: 1,
                    channelDisplays: [
                        WaveformChannelDisplay(
                            channelLabel: "Lead II",
                            referencedWaveformChannels: [1, 2],
                            recommendedDisplayCIELabValue: [45000, 32768, 32768],
                            channelPosition: 0.5,
                            displayShadingFlag: .baseline,
                            fractionalChannelDisplayScale: 1.0,
                            absoluteChannelDisplayScale: 10.0
                        )
                    ]
                )
            ],
            annotations: [
                WaveformPresentationAnnotation(
                    unformattedTextValue: "PVC Beat",
                    annotationGroupNumber: 1,
                    referencedWaveformChannels: [1, 2],
                    temporalRangeType: "POINT",
                    referencedSamplePositions: [512],
                    referencedTimeOffsets: [1.024]
                )
            ]
        )

        let patient = PresentationStatePatientContext(
            patientName: "Doe^John",
            patientID: "PAT-001",
            studyInstanceUID: "1.2.826.0.1.3680043.8.498.99"
        )
        let ds = WaveformPresentationStateBuilder().buildDataSet(
            from: state,
            patient: patient,
            seriesInstanceUID: "1.2.826.0.1.3680043.8.498.102"
        )
        let parsed = try WaveformPresentationStateParser().parse(dataSet: ds)

        XCTAssertEqual(parsed.sopInstanceUID, state.sopInstanceUID)
        XCTAssertEqual(parsed.sopClassUID, .waveformPresentationStateStorage)
        XCTAssertEqual(parsed.presentationLabel, "ECG_STANDARD")
        XCTAssertEqual(parsed.presentationDescription, "12-Lead 25 mm/s Display")
        XCTAssertEqual(parsed.waveformDataDisplayScale, 25.0)
        XCTAssertEqual(parsed.referencedSeries.count, 1)
        XCTAssertEqual(parsed.presentationGroups.count, 1)
        XCTAssertEqual(parsed.presentationGroups[0].channelDisplays.first?.channelLabel, "Lead II")
        XCTAssertEqual(parsed.presentationGroups[0].channelDisplays.first?.referencedWaveformChannels, [1, 2])
        XCTAssertEqual(parsed.presentationGroups[0].channelDisplays.first?.displayShadingFlag, WaveformDisplayShadingFlag.baseline)
        XCTAssertEqual(parsed.annotations.count, 1)
        XCTAssertEqual(parsed.annotations[0].unformattedTextValue, "PVC Beat")
        XCTAssertEqual(parsed.annotations[0].referencedSamplePositions, [512])
    }

    // MARK: - Grayscale Presentation State auto Type-1 Date/Time & Description

    func testGrayscalePresentationStateBuilderAutoPopulatesType1DateAndDescription() throws {
        let gsps = GrayscalePresentationState(
            sopInstanceUID: "1.2.826.0.1.3680043.8.498.777.1",
            instanceNumber: 1,
            presentationLabel: "LUNG_VIEW",
            presentationDescription: "Custom Lung Window",
            presentationCreationDate: nil,
            presentationCreationTime: nil,
            referencedSeries: [
                ReferencedSeries(
                    seriesInstanceUID: "1.2.3.4",
                    referencedImages: [
                        ReferencedImage(sopClassUID: "1.2.840.10008.5.1.4.1.1.2", sopInstanceUID: "1.2.3.4.5")
                    ]
                )
            ]
        )
        let patient = PresentationStatePatientContext(
            patientName: "Doe^John",
            patientID: "PAT-001",
            studyInstanceUID: "1.2.3"
        )
        let ds = GrayscalePresentationStateBuilder().buildDataSet(
            from: gsps,
            patient: patient,
            seriesInstanceUID: "1.2.3.99",
            seriesNumber: 5000
        )
        XCTAssertNotNil(ds.string(for: .presentationCreationDate))
        XCTAssertNotNil(ds.string(for: .presentationCreationTime))
        XCTAssertEqual(ds.string(for: .contentDescription), "Custom Lung Window")
    }

    // MARK: - SegmentationBuilder Multi-Slice Binary & Source Series UID

    func testSegmentationBuilderMultiSliceBinaryAndSourceSeriesUID() throws {
        let builder = SegmentationBuilder(
            rows: 4,
            columns: 4,
            segmentationType: .binary,
            studyInstanceUID: "1.2.826.0.1.3680043.8.498.199",
            seriesInstanceUID: "1.2.826.0.1.3680043.8.498.200"
        )
        builder.addSourceImage(
            sopClassUID: "1.2.840.10008.5.1.4.1.1.2",
            sopInstanceUID: "1.2.3.1",
            seriesInstanceUID: "1.2.826.0.1.3680043.8.498.150"
        )
        builder.addSourceImage(
            sopClassUID: "1.2.840.10008.5.1.4.1.1.2",
            sopInstanceUID: "1.2.3.2",
            seriesInstanceUID: "1.2.826.0.1.3680043.8.498.150"
        )
        try builder.addBinarySegmentDefinition(
            number: 1,
            label: "Liver",
            category: CodedConcept(codeValue: "123037004", codingSchemeDesignator: "SCT", codeMeaning: "Anatomical Structure"),
            type: CodedConcept(codeValue: "10200004", codingSchemeDesignator: "SCT", codeMeaning: "Liver")
        )
        let mask1: [UInt8] = [1, 0, 1, 0, 0, 1, 0, 1, 1, 1, 0, 0, 0, 0, 1, 1]
        let mask2: [UInt8] = [0, 1, 0, 1, 1, 0, 1, 0, 0, 0, 1, 1, 1, 1, 0, 0]
        try builder.addBinaryFrame(
            segmentNumber: 1,
            mask: mask1,
            imagePositionPatient: [0.0, 0.0, 10.0],
            imageOrientationPatient: [1, 0, 0, 0, 1, 0],
            derivationImage: DerivationImage(sourceImages: [
                SourceImage(sopClassUID: "1.2.840.10008.5.1.4.1.1.2", sopInstanceUID: "1.2.3.1")
            ])
        )
        try builder.addBinaryFrame(
            segmentNumber: 1,
            mask: mask2,
            imagePositionPatient: [0.0, 0.0, 12.5],
            imageOrientationPatient: [1, 0, 0, 0, 1, 0],
            derivationImage: DerivationImage(sourceImages: [
                SourceImage(sopClassUID: "1.2.840.10008.5.1.4.1.1.2", sopInstanceUID: "1.2.3.2")
            ])
        )

        let built = try builder.build()
        let ds = try built.segmentation.buildDataSet(pixelData: built.pixelData)
        let seg = try SegmentationParser.parse(from: ds)
        XCTAssertEqual(seg.numberOfSegments, 1)
        XCTAssertEqual(seg.numberOfFrames, 2)
        XCTAssertEqual(seg.referencedSeries.first?.seriesInstanceUID, "1.2.826.0.1.3680043.8.498.150")
        XCTAssertEqual(seg.referencedSeries.first?.referencedInstances.count, 2)
        XCTAssertEqual(seg.perFrameFunctionalGroups.count, 2)
        XCTAssertEqual(seg.perFrameFunctionalGroups[1].planePosition?.imagePositionPatient, [0.0, 0.0, 12.5])
    }

    // MARK: - SRDocumentBuilder Fluent Observers / Evidence / Predecessors

    func testSRDocumentBuilderFluentObserversAndEvidenceRoundTrip() throws {
        let doc = try SRDocumentBuilder(documentType: .comprehensiveSR)
            .withPatientID("P-99")
            .withPatientName("Smith^Alice")
            .withStudyInstanceUID("1.2.3.10")
            .withSeriesInstanceUID("1.2.3.11")
            .withDocumentTitle(CodedConcept(codeValue: "126000", codingSchemeDesignator: "DCM", codeMeaning: "Imaging Measurement Report"))
            .withCompletionFlag(.complete)
            .withVerificationFlag(.verified)
            .withVerifyingObservers([
                VerifyingObserver(name: "Reader^Chief", organization: "Hospital", verificationDateTime: "20261204120000")
            ])
            .withEvidenceReferences([
                HierarchicalSOPReference(
                    studyInstanceUID: "1.2.3.10",
                    seriesInstanceUID: "1.2.3.12",
                    sopClassUID: "1.2.840.10008.5.1.4.1.1.2",
                    sopInstanceUID: "1.2.3.13"
                )
            ])
            .addText(conceptName: CodedConcept(codeValue: "121071", codingSchemeDesignator: "DCM", codeMeaning: "Finding"), value: "Normal")
            .build()

        let ds = try SRDocumentSerializer().serialize(document: doc)
        let reparsed = try SRDocumentParser().parse(dataSet: ds)
        XCTAssertEqual(reparsed.verifyingObservers.count, 1)
        XCTAssertEqual(reparsed.verifyingObservers.first?.name, "Reader^Chief")
        XCTAssertEqual(reparsed.evidenceReferences.count, 1)
        XCTAssertEqual(reparsed.evidenceReferences.first?.studyInstanceUID, "1.2.3.10")
    }

    // MARK: - TagEditor 1-Based Nested Sequence Paths

    func testTagEditorNestedSequencePathSetAndDelete() throws {
        var ds = DataSet()
        let item1 = SequenceItem(elements: [
            DataElement.string(tag: Tag(group: 0x0008, element: 0x0100), vr: .SH, value: "OLD1"),
            DataElement.string(tag: Tag(group: 0x0008, element: 0x0104), vr: .LO, value: "Old Meaning")
        ])
        let item2 = SequenceItem(elements: [
            DataElement.string(tag: Tag(group: 0x0008, element: 0x0100), vr: .SH, value: "KEEP2")
        ])
        ds[Tag(group: 0x0008, element: 0x1032)] = DataElement(
            tag: Tag(group: 0x0008, element: 0x1032),
            vr: .SQ,
            length: 0xFFFFFFFF,
            valueData: Data(),
            sequenceItems: [item1, item2]
        )

        let editor = TagEditor()
        let path = try XCTUnwrap(editor.parseTagPath("(0008,1032)[1]/(0008,0100)"))
        try editor.setValue("NEW1", at: path, in: &ds)
        XCTAssertEqual(ds.sequence(for: Tag(group: 0x0008, element: 0x1032))?[0].string(for: Tag(group: 0x0008, element: 0x0100)), "NEW1")
        XCTAssertEqual(ds.sequence(for: Tag(group: 0x0008, element: 0x1032))?[1].string(for: Tag(group: 0x0008, element: 0x0100)), "KEEP2")

        let delPath = try XCTUnwrap(editor.parseTagPath("(0008,1032)[1]/(0008,0104)"))
        try editor.delete(at: delPath, in: &ds)
        XCTAssertNil(ds.sequence(for: Tag(group: 0x0008, element: 0x1032))?[0][Tag(group: 0x0008, element: 0x0104)])

        // Out-of-bounds 1-based item index must fail transactionally
        let badPath = try XCTUnwrap(editor.parseTagPath("(0008,1032)[9]/(0008,0100)"))
        XCTAssertThrowsError(try editor.setValue("FAIL", at: badPath, in: &ds))
    }

    // MARK: - ConfidentialityEngine Pseudonyms, Deterministic UID Generator & Burned-In PHI Risk

    func testConfidentialityEnginePseudonymAndDeterministicUIDGenerator() throws {
        var ds = DataSet()
        ds.setString("Real^Patient", for: .patientName, vr: .PN)
        ds.setString("MRN-12345", for: .patientID, vr: .LO)
        ds.setString("1.2.826.0.1.3680043.8.498.500", for: .studyInstanceUID, vr: .UI)
        ds.setString("1.2.826.0.1.3680043.8.498.501", for: .sopInstanceUID, vr: .UI)
        ds.setString("US", for: .modality, vr: .CS)
        ds.setString("YES", for: Tag(group: 0x0028, element: 0x0301), vr: .CS)

        let risk = ConfidentialityEngine.assessBurnedInPHIRisk(in: ds)
        XCTAssertEqual(risk.level, .confirmed)
        XCTAssertTrue(risk.requiresRedaction)

        var options = ConfidentialityProfile.Options.basic
        options.patientNameReplacement = "STUDY_SUBJ_01"
        options.patientIDReplacement = "SUBJ-001"

        let deterministicGen: ConfidentialityEngine.UIDGeneratorClosure = { orig in
            "2.25.99999.\(orig.split(separator: ".").last ?? "0")"
        }
        var engine = ConfidentialityEngine(options: options, uidGenerator: deterministicGen)
        let (out, _) = engine.deidentify(ds)

        XCTAssertEqual(out.string(for: .patientName), "STUDY_SUBJ_01")
        XCTAssertEqual(out.string(for: .patientID), "SUBJ-001")
        XCTAssertEqual(out.string(for: .studyInstanceUID), "2.25.99999.500")
        XCTAssertEqual(out.string(for: .sopInstanceUID), "2.25.99999.501")

        // Verify CID 7050 codes: 113100 Basic Profile, and enum cleanPixelDataOption == 113101
        let methodSeq = out.sequence(for: Tag(group: 0x0012, element: 0x0064)) ?? []
        let codes = methodSeq.compactMap { $0.string(for: Tag(group: 0x0008, element: 0x0100)) }
        XCTAssertTrue(codes.contains("113100"))
        XCTAssertEqual(ConfidentialityProfile.DeidentificationMethodCode.cleanPixelDataOption.rawValue, "113101")
    }

    // MARK: - EOT on BoundedDICOMFile & StreamingDICOMFrameReader

    func testExtendedOffsetTableAndStreamingDICOMFrameReader() throws {
        // Construct an encapsulated 2-frame Part 10 DICOM file with EOT (7FE0,0001) + (7FE0,0002)
        // Frame 0: 3 bytes (padded to 4 in fragment, length=3 in EOT Lengths so pad byte is trimmed!)
        // Frame 1: 4 bytes
        let frame0 = Data([0xAA, 0xBB, 0xCC])
        let frame0Padded = Data([0xAA, 0xBB, 0xCC, 0x00])
        let frame1 = Data([0x11, 0x22, 0x33, 0x44])

        func le16(_ v: UInt16) -> Data { var x = v.littleEndian; return Data(bytes: &x, count: 2) }
        func le32(_ v: UInt32) -> Data { var x = v.littleEndian; return Data(bytes: &x, count: 4) }
        func le64(_ v: UInt64) -> Data { var x = v.littleEndian; return Data(bytes: &x, count: 8) }

        var eotOffsets = Data()
        eotOffsets.append(le64(0))
        eotOffsets.append(le64(UInt64(8 + frame0Padded.count))) // item header (8) + 4 bytes = 12

        var eotLengths = Data()
        eotLengths.append(le64(UInt64(frame0.count))) // 3 (odd!)
        eotLengths.append(le64(UInt64(frame1.count))) // 4

        var ds = DataSet()
        ds.setString("1.2.840.10008.5.1.4.1.1.2", for: .sopClassUID, vr: .UI)
        ds.setString("1.2.826.0.1.3680043.8.498.808.1", for: .sopInstanceUID, vr: .UI)
        ds.setString("2", for: .numberOfFrames, vr: .IS)
        ds.setUInt16(2, for: .rows)
        ds.setUInt16(2, for: .columns)
        ds.setUInt16(8, for: .bitsAllocated)
        ds.setUInt16(8, for: .bitsStored)
        ds.setUInt16(7, for: .highBit)
        ds.setUInt16(1, for: .samplesPerPixel)
        ds.setString("MONOCHROME2", for: .photometricInterpretation, vr: .CS)
        ds[Tag(group: 0x7FE0, element: 0x0001)] = DataElement(
            tag: Tag(group: 0x7FE0, element: 0x0001),
            vr: .OV,
            length: UInt32(eotOffsets.count),
            valueData: eotOffsets
        )
        ds[Tag(group: 0x7FE0, element: 0x0002)] = DataElement(
            tag: Tag(group: 0x7FE0, element: 0x0002),
            vr: .OV,
            length: UInt32(eotLengths.count),
            valueData: eotLengths
        )

        let file = DICOMFile.create(
            dataSet: ds,
            transferSyntaxUID: TransferSyntax.jpeg2000Lossless.uid
        )
        var rawBytes = try file.write()
        // Append encapsulated Pixel Data (7FE0,0010) OB undefined length with empty BOT + 2 fragments + seq delim
        rawBytes.append(le16(0x7FE0)); rawBytes.append(le16(0x0010))
        rawBytes.append(contentsOf: [0x4F, 0x42, 0x00, 0x00]) // OB + reserved
        rawBytes.append(le32(0xFFFF_FFFF))
        // Empty BOT
        rawBytes.append(le16(0xFFFE)); rawBytes.append(le16(0xE000)); rawBytes.append(le32(0))
        // Fragment 0
        rawBytes.append(le16(0xFFFE)); rawBytes.append(le16(0xE000)); rawBytes.append(le32(UInt32(frame0Padded.count)))
        rawBytes.append(frame0Padded)
        // Fragment 1
        rawBytes.append(le16(0xFFFE)); rawBytes.append(le16(0xE000)); rawBytes.append(le32(UInt32(frame1.count)))
        rawBytes.append(frame1)
        // Sequence Delimitation Item
        rawBytes.append(le16(0xFFFE)); rawBytes.append(le16(0xE0DD)); rawBytes.append(le32(0))

        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("dicomkit-v330-stream-\(UUID().uuidString).dcm")
        try rawBytes.write(to: tmpURL)
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        // 1. BoundedDICOMFile.readEncapsulatedFrameOutcome
        let budget = try DICOMAllocationBudget()
        let source = try VerifiedFileByteSource(url: tmpURL, budget: budget)
        let boundedOptions = try XCTUnwrap(BoundedParsingOptions.make(
            allowedTransferSyntaxMask: BoundedTransferSyntax.allSupportedMask,
            strictEncapsulation: true
        ))
        let bounded = try DICOMFile.readBoundedOutcome(from: source, options: boundedOptions).get()
        switch bounded.readEncapsulatedFrameOutcome(at: 0, numberOfFrames: 2) {
        case .success(let f0):
            let f0Data = f0.withUnsafeBytes { Data($0) }
            XCTAssertEqual(f0Data, frame0)
        case .failure(let err): XCTFail("Expected frame 0 success, got \(err)")
        }
        switch bounded.readEncapsulatedFrameOutcome(at: 1, numberOfFrames: 2) {
        case .success(let f1):
            let f1Data = f1.withUnsafeBytes { Data($0) }
            XCTAssertEqual(f1Data, frame1)
        case .failure(let err): XCTFail("Expected frame 1 success, got \(err)")
        }

        // 2. StreamingDICOMFrameReader via POSIX pread
        let reader = try StreamingDICOMFrameReader(url: tmpURL)
        XCTAssertEqual(reader.numberOfFrames, 2)
        XCTAssertEqual(try reader.readFrameData(at: 0), frame0)
        XCTAssertEqual(try reader.readFrameData(at: 1), frame1)
    }

    // MARK: - CP-246 Private Undefined-Length UN Sequence Recovery

    func testCP246PrivateUndefinedLengthUNSequenceRecovery() throws {
        func le16(_ v: UInt16) -> Data { var x = v.littleEndian; return Data(bytes: &x, count: 2) }
        func le32(_ v: UInt32) -> Data { var x = v.littleEndian; return Data(bytes: &x, count: 4) }

        var ds = DataSet()
        ds.setString("1.2.840.10008.5.1.4.1.1.2", for: .sopClassUID, vr: .UI)
        ds.setString("1.2.826.0.1.3680043.8.498.246.1", for: .sopInstanceUID, vr: .UI)
        let baseFile = DICOMFile.create(dataSet: ds, transferSyntaxUID: TransferSyntax.explicitVRLittleEndian.uid)
        var bytes = try baseFile.write()

        // Append private undefined-length UN sequence (0009,1010) with an Implicit VR Little Endian item
        // followed by a valid top-level element (0010,0010) PatientName
        bytes.append(le16(0x0009)); bytes.append(le16(0x1010))
        bytes.append(contentsOf: [0x55, 0x4E, 0x00, 0x00]) // UN + 2 reserved
        bytes.append(le32(0xFFFF_FFFF))
        // Item (FFFE,E000) defined length = 12 (tag 0009,1011 len 4 "TEST")
        bytes.append(le16(0xFFFE)); bytes.append(le16(0xE000)); bytes.append(le32(12))
        bytes.append(le16(0x0009)); bytes.append(le16(0x1011)); bytes.append(le32(4))
        bytes.append(Data("TEST".utf8))
        // Sequence Delimitation Item
        bytes.append(le16(0xFFFE)); bytes.append(le16(0xE0DD)); bytes.append(le32(0))

        // Trailing standard element (0010,0010) PN "DOE^CP246 "
        let pn = Data("DOE^CP246 ".utf8)
        bytes.append(le16(0x0010)); bytes.append(le16(0x0010))
        bytes.append(contentsOf: [0x50, 0x4E]) // PN
        bytes.append(le16(UInt16(pn.count)))
        bytes.append(pn)

        let parsed = try DICOMFile.read(from: bytes, options: .strict)
        XCTAssertEqual(parsed.dataSet.string(for: .patientName), "DOE^CP246")
        let privSeq = parsed.dataSet[Tag(group: 0x0009, element: 0x1010)]
        XCTAssertEqual(privSeq?.vr, .SQ)
        XCTAssertEqual(privSeq?.sequenceItems?.count, 1)
    }

    // MARK: - SUVCalculator Janmahasatian Meters^2 Conformance

    func testSUVJanmahasatianUsesHeightInMetersSquared() {
        // Male 80 kg, 1.80 m: LBM = (9270 * 80) / (6680 + 216 * (80 / 3.24)) = 741600 / 12013.3333 = 61.7314 kg
        let lbm = SUVCalculator.leanBodyMassJanmahasatian(weight: 80.0, height: 1.80, sex: .male)
        XCTAssertNotNil(lbm)
        XCTAssertEqual(lbm ?? 0, 61.7314, accuracy: 0.05)

        let zeroHeight = SUVCalculator.leanBodyMassJanmahasatian(weight: 80.0, height: 0.0, sex: .female)
        XCTAssertNil(zeroHeight)
    }
}
