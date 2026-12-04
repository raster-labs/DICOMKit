//
// WaveformPresentationState.swift
// DICOMKit
//
// DICOM Waveform Presentation State Storage (1.2.840.10008.5.1.4.1.1.9.100.1)
// and Waveform Acquisition Presentation State Storage (1.2.840.10008.5.1.4.1.1.9.100.2)
// model, parser, and builder.
//
// Reference: PS3.3 A.86 (Waveform Presentation State IOD), C.11.27 (Waveform Presentation Module),
//            C.10.10 (Waveform Annotation Module).
//

import Foundation
import DICOMCore

/// Display shading mode for a waveform channel (PS3.3 Table C.11.27-1, tag `(003A,0246)`).
public enum WaveformDisplayShadingFlag: String, Sendable, Equatable, Hashable, CaseIterable, Codable {
    case none = "NONE"
    case baseline = "BASELINE"
    case gradient = "GRADIENT"
}

/// Per-channel visual styling within a Waveform Presentation Group (PS3.3 Table C.11.27-1, `(003A,0242)`).
public struct WaveformChannelDisplay: Sendable, Equatable, Hashable {
    /// Human-readable channel label (e.g., `"Lead II"`), tag `(003A,0203)`.
    public let channelLabel: String?
    /// Referenced waveform channels `(0040,A0B0)` as pairs `(multiplexGroupNumber, channelNumber)` (1-based).
    public let referencedWaveformChannels: [UInt16]
    /// Recommended display CIELab color `(003A,0244)` (`[L, a, b]` in `0...65535`).
    public let recommendedDisplayCIELabValue: [UInt16]?
    /// Relative vertical channel position `(003A,0245)` (`0.0...1.0`).
    public let channelPosition: Float?
    /// Display shading flag `(003A,0246)`.
    public let displayShadingFlag: WaveformDisplayShadingFlag?
    /// Fractional channel display scale `(003A,0247)`.
    public let fractionalChannelDisplayScale: Float?
    /// Absolute channel display scale `(003A,0248)` (e.g. `mm/mV`).
    public let absoluteChannelDisplayScale: Float?

    public init(
        channelLabel: String? = nil,
        referencedWaveformChannels: [UInt16] = [],
        recommendedDisplayCIELabValue: [UInt16]? = nil,
        channelPosition: Float? = nil,
        displayShadingFlag: WaveformDisplayShadingFlag? = nil,
        fractionalChannelDisplayScale: Float? = nil,
        absoluteChannelDisplayScale: Float? = nil
    ) {
        self.channelLabel = channelLabel
        self.referencedWaveformChannels = referencedWaveformChannels
        self.recommendedDisplayCIELabValue = recommendedDisplayCIELabValue
        self.channelPosition = channelPosition
        self.displayShadingFlag = displayShadingFlag
        self.fractionalChannelDisplayScale = fractionalChannelDisplayScale
        self.absoluteChannelDisplayScale = absoluteChannelDisplayScale
    }
}

/// A Waveform Presentation Group item inside `(003A,0240)` (PS3.3 Table C.11.27-1).
public struct WaveformPresentationGroup: Sendable, Equatable, Hashable {
    /// Presentation Group Number `(003A,0241)` (1-based).
    public let presentationGroupNumber: UInt16
    /// Channel Display Sequence `(003A,0242)` entries.
    public let channelDisplays: [WaveformChannelDisplay]

    public init(
        presentationGroupNumber: UInt16 = 1,
        channelDisplays: [WaveformChannelDisplay] = []
    ) {
        self.presentationGroupNumber = presentationGroupNumber
        self.channelDisplays = channelDisplays
    }
}

/// Temporal annotation entry in Waveform Annotation Sequence `(0040,B020)` (PS3.3 Table C.10-10).
public struct WaveformPresentationAnnotation: Sendable, Equatable, Hashable {
    /// Unformatted annotation text `(0070,0006)`.
    public let unformattedTextValue: String
    /// Annotation Group Number `(0040,A180)`.
    public let annotationGroupNumber: UInt16
    /// Referenced Waveform Channels `(0040,A0B0)` (1-based pairs `[multiplexGroup, channel]`).
    public let referencedWaveformChannels: [UInt16]
    /// Temporal Range Type `(0040,A130)` (e.g. `"POINT"`, `"BEGIN"`, `"END"`, `"SEGMENT"`, `"MULTIPOINT"`).
    public let temporalRangeType: String?
    /// Referenced Sample Positions `(0040,A132)` (1-based).
    public let referencedSamplePositions: [UInt32]
    /// Referenced Time Offsets `(0040,A138)` in seconds.
    public let referencedTimeOffsets: [Double]

    public init(
        unformattedTextValue: String,
        annotationGroupNumber: UInt16 = 1,
        referencedWaveformChannels: [UInt16] = [],
        temporalRangeType: String? = nil,
        referencedSamplePositions: [UInt32] = [],
        referencedTimeOffsets: [Double] = []
    ) {
        self.unformattedTextValue = unformattedTextValue
        self.annotationGroupNumber = annotationGroupNumber
        self.referencedWaveformChannels = referencedWaveformChannels
        self.temporalRangeType = temporalRangeType
        self.referencedSamplePositions = referencedSamplePositions
        self.referencedTimeOffsets = referencedTimeOffsets
    }
}

/// DICOM Waveform Presentation State (`1.2.840.10008.5.1.4.1.1.9.100.1` / `.9.100.2`).
public struct WaveformPresentationState: PresentationState, Sendable, Equatable {
    public let sopInstanceUID: String
    public let sopClassUID: String
    public let instanceNumber: Int?
    public let presentationLabel: String?
    public let presentationDescription: String?
    public let presentationCreationDate: DICOMDate?
    public let presentationCreationTime: DICOMTime?
    public let presentationCreatorsName: DICOMPersonName?
    public let referencedSeries: [ReferencedSeries]

    /// Horizontal display sweep scale `(003A,0230)` (e.g., `25.0` mm/s).
    public let waveformDataDisplayScale: Float?
    /// Background color CIELab `(003A,0231)` (`[L, a, b]`).
    public let waveformDisplayBackgroundCIELabValue: [UInt16]?
    /// Presentation groups `(003A,0240)`.
    public let presentationGroups: [WaveformPresentationGroup]
    /// Waveform annotations `(0040,B020)`.
    public let annotations: [WaveformPresentationAnnotation]

    public init(
        sopInstanceUID: String,
        sopClassUID: String = .waveformPresentationStateStorage,
        instanceNumber: Int? = 1,
        presentationLabel: String? = nil,
        presentationDescription: String? = nil,
        presentationCreationDate: DICOMDate? = nil,
        presentationCreationTime: DICOMTime? = nil,
        presentationCreatorsName: DICOMPersonName? = nil,
        referencedSeries: [ReferencedSeries] = [],
        waveformDataDisplayScale: Float? = nil,
        waveformDisplayBackgroundCIELabValue: [UInt16]? = nil,
        presentationGroups: [WaveformPresentationGroup] = [],
        annotations: [WaveformPresentationAnnotation] = []
    ) {
        self.sopInstanceUID = sopInstanceUID
        self.sopClassUID = sopClassUID
        self.instanceNumber = instanceNumber
        self.presentationLabel = presentationLabel
        self.presentationDescription = presentationDescription
        self.presentationCreationDate = presentationCreationDate
        self.presentationCreationTime = presentationCreationTime
        self.presentationCreatorsName = presentationCreatorsName
        self.referencedSeries = referencedSeries
        self.waveformDataDisplayScale = waveformDataDisplayScale
        self.waveformDisplayBackgroundCIELabValue = waveformDisplayBackgroundCIELabValue
        self.presentationGroups = presentationGroups
        self.annotations = annotations
    }
}

/// Parser for DICOM Waveform Presentation State objects (`1.2.840.10008.5.1.4.1.1.9.100.1` / `.2`).
public struct WaveformPresentationStateParser: Sendable {
    public enum ParseError: Error, Sendable, Equatable, CustomStringConvertible {
        case invalidSOPClass(String)
        case missingSOPInstanceUID

        public var description: String {
            switch self {
            case .invalidSOPClass(let uid):
                return "Unsupported SOP Class UID for Waveform Presentation State: \(uid)"
            case .missingSOPInstanceUID:
                return "Waveform Presentation State is missing required SOP Instance UID (0008,0018)"
            }
        }
    }

    public init() {}

    public func parse(file: DICOMFile) throws -> WaveformPresentationState {
        try parse(dataSet: file.dataSet)
    }

    public func parse(contentsOf url: URL) throws -> WaveformPresentationState {
        let file = try DICOMFile.read(from: url)
        return try parse(dataSet: file.dataSet)
    }

    public func parse(dataSet: DataSet) throws -> WaveformPresentationState {
        let sopClass = (dataSet.string(for: .sopClassUID) ?? "")
            .trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n\0"))
        guard sopClass == .waveformPresentationStateStorage
                || sopClass == .waveformAcquisitionPresentationStateStorage else {
            throw ParseError.invalidSOPClass(sopClass)
        }
        guard let sopInstance = dataSet.string(for: .sopInstanceUID)?
            .trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n\0")),
              !sopInstance.isEmpty else {
            throw ParseError.missingSOPInstanceUID
        }

        let instanceNumber = dataSet.string(for: .instanceNumber)
            .flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let label = dataSet.string(for: .contentLabel)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let description = dataSet.string(for: .contentDescription)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let creationDate = dataSet.string(for: .presentationCreationDate)
            .flatMap { DICOMDate.parse($0) }
        let creationTime = dataSet.string(for: .presentationCreationTime)
            .flatMap { DICOMTime.parse($0) }
        let creatorName = dataSet.string(for: .contentCreatorName)
            .flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : DICOMPersonName.parse($0) }

        // Referenced Series Sequence (0008,1115) -> Referenced Instance Sequence (0008,114A) or Referenced Image Sequence (0008,1140)
        var referencedSeries: [ReferencedSeries] = []
        if let seriesSeq = dataSet.sequence(for: .referencedSeriesSequence) {
            for seriesItem in seriesSeq {
                let seriesUID = (seriesItem.string(for: .seriesInstanceUID) ?? "")
                    .trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n\0"))
                let instanceSeq = seriesItem[.referencedInstanceSequence]?.sequenceItems
                    ?? seriesItem[.referencedImageSequence]?.sequenceItems
                    ?? []
                var refs: [ReferencedImage] = []
                for instItem in instanceSeq {
                    let refClass = (instItem.string(for: .referencedSOPClassUID) ?? "")
                        .trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n\0"))
                    let refInst = (instItem.string(for: .referencedSOPInstanceUID) ?? "")
                        .trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n\0"))
                    if !refInst.isEmpty {
                        refs.append(ReferencedImage(sopClassUID: refClass, sopInstanceUID: refInst))
                    }
                }
                if !seriesUID.isEmpty || !refs.isEmpty {
                    referencedSeries.append(ReferencedSeries(seriesInstanceUID: seriesUID, referencedImages: refs))
                }
            }
        }

        let displayScale = Self.readFloat32(from: dataSet[.waveformDataDisplayScale])
        let bgCIELab = Self.readUInt16Array(from: dataSet[.waveformDisplayBackgroundCIELabValue])

        var groups: [WaveformPresentationGroup] = []
        if let groupSeq = dataSet.sequence(for: .waveformPresentationGroupSequence) {
            for (gIdx, gItem) in groupSeq.enumerated() {
                let groupNum = gItem[.presentationGroupNumber]?.uint16Value ?? UInt16(gIdx + 1)
                var channels: [WaveformChannelDisplay] = []
                if let chSeq = gItem[.channelDisplaySequence]?.sequenceItems {
                    for chItem in chSeq {
                        let chLabel = chItem.string(for: .channelLabel)?
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        let refCh = Self.readUInt16Array(from: chItem[.referencedWaveformChannels]) ?? []
                        let cieLab = Self.readUInt16Array(from: chItem[.channelRecommendedDisplayCIELabValue])
                        let pos = Self.readFloat32(from: chItem[.channelPosition])
                        let shading = chItem.string(for: .displayShadingFlag)
                            .flatMap { WaveformDisplayShadingFlag(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()) }
                        let fracScale = Self.readFloat32(from: chItem[.fractionalChannelDisplayScale])
                        let absScale = Self.readFloat32(from: chItem[.absoluteChannelDisplayScale])
                        channels.append(WaveformChannelDisplay(
                            channelLabel: chLabel,
                            referencedWaveformChannels: refCh,
                            recommendedDisplayCIELabValue: cieLab,
                            channelPosition: pos,
                            displayShadingFlag: shading,
                            fractionalChannelDisplayScale: fracScale,
                            absoluteChannelDisplayScale: absScale
                        ))
                    }
                }
                groups.append(WaveformPresentationGroup(
                    presentationGroupNumber: groupNum,
                    channelDisplays: channels
                ))
            }
        }

        var annotations: [WaveformPresentationAnnotation] = []
        if let annSeq = dataSet.sequence(for: .waveformAnnotationSequence) {
            for annItem in annSeq {
                let text = annItem.string(for: .unformattedTextValue)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let groupNum = annItem[.annotationGroupNumber]?.uint16Value ?? 1
                let refCh = Self.readUInt16Array(from: annItem[.referencedWaveformChannels]) ?? []
                let rangeType = annItem.string(for: .temporalRangeType)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let samplePositions = Self.readUInt32Array(from: annItem[.referencedSamplePositions]) ?? []
                let timeOffsets: [Double] = {
                    if let raw = annItem.string(for: .referencedTimeOffsets) {
                        return raw.split(separator: "\\").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                    }
                    return []
                }()
                annotations.append(WaveformPresentationAnnotation(
                    unformattedTextValue: text,
                    annotationGroupNumber: groupNum,
                    referencedWaveformChannels: refCh,
                    temporalRangeType: rangeType,
                    referencedSamplePositions: samplePositions,
                    referencedTimeOffsets: timeOffsets
                ))
            }
        }

        return WaveformPresentationState(
            sopInstanceUID: sopInstance,
            sopClassUID: sopClass,
            instanceNumber: instanceNumber,
            presentationLabel: label,
            presentationDescription: description,
            presentationCreationDate: creationDate,
            presentationCreationTime: creationTime,
            presentationCreatorsName: creatorName,
            referencedSeries: referencedSeries,
            waveformDataDisplayScale: displayScale,
            waveformDisplayBackgroundCIELabValue: bgCIELab,
            presentationGroups: groups,
            annotations: annotations
        )
    }

    private static func readFloat32(from element: DataElement?) -> Float? {
        guard let el = element else { return nil }
        if let v = el.float32Value { return v }
        guard el.valueData.count >= 4 else { return nil }
        let bits = el.valueData.withUnsafeBytes { raw -> UInt32 in
            UInt32(littleEndian: raw.loadUnaligned(as: UInt32.self))
        }
        return Float(bitPattern: bits)
    }

    private static func readUInt16Array(from element: DataElement?) -> [UInt16]? {
        guard let el = element else { return nil }
        if let vals = el.uint16Values, !vals.isEmpty { return vals }
        guard el.valueData.count >= 2 else { return nil }
        let count = el.valueData.count / 2
        var out: [UInt16] = []
        out.reserveCapacity(count)
        el.valueData.withUnsafeBytes { raw in
            for i in 0..<count {
                let lo = UInt16(raw[i * 2])
                let hi = UInt16(raw[i * 2 + 1])
                out.append(lo | (hi << 8))
            }
        }
        return out
    }

    private static func readUInt32Array(from element: DataElement?) -> [UInt32]? {
        guard let el = element else { return nil }
        if let vals = el.uint32Values, !vals.isEmpty { return vals }
        guard el.valueData.count >= 4 else { return nil }
        let count = el.valueData.count / 4
        var out: [UInt32] = []
        out.reserveCapacity(count)
        el.valueData.withUnsafeBytes { raw in
            for i in 0..<count {
                let b0 = UInt32(raw[i * 4])
                let b1 = UInt32(raw[i * 4 + 1])
                let b2 = UInt32(raw[i * 4 + 2])
                let b3 = UInt32(raw[i * 4 + 3])
                out.append(b0 | (b1 << 8) | (b2 << 16) | (b3 << 24))
            }
        }
        return out
    }
}

/// Builder for DICOM Waveform Presentation State objects (`1.2.840.10008.5.1.4.1.1.9.100.1` / `.2`).
public struct WaveformPresentationStateBuilder: Sendable {
    public static let sopClassUID: String = .waveformPresentationStateStorage
    public static let modality: String = Modality.pr.rawValue

    public init() {}

    public func buildDataSet(
        from state: WaveformPresentationState,
        patient: PresentationStatePatientContext,
        seriesInstanceUID: String,
        seriesNumber: Int = 5006
    ) -> DataSet {
        var dataSet = DataSet()

        // MARK: SOP Common
        let sopClass = state.sopClassUID.isEmpty ? Self.sopClassUID : state.sopClassUID
        dataSet.setString(sopClass, for: .sopClassUID, vr: .UI)
        dataSet.setString(state.sopInstanceUID, for: .sopInstanceUID, vr: .UI)
        if let cs = patient.specificCharacterSet {
            dataSet.setString(cs, for: .specificCharacterSet, vr: .CS)
        }

        // MARK: Patient
        dataSet.setString(patient.patientName ?? "", for: .patientName, vr: .PN)
        dataSet.setString(patient.patientID ?? "", for: .patientID, vr: .LO)
        dataSet.setString(patient.patientBirthDate ?? "", for: .patientBirthDate, vr: .DA)
        dataSet.setString(patient.patientSex ?? "", for: .patientSex, vr: .CS)
        if let issuer = patient.issuerOfPatientID {
            dataSet.setString(issuer, for: .issuerOfPatientID, vr: .LO)
        }

        // MARK: General Study
        dataSet.setString(patient.studyInstanceUID, for: .studyInstanceUID, vr: .UI)
        dataSet.setString(patient.studyDate ?? "", for: .studyDate, vr: .DA)
        dataSet.setString(patient.studyTime ?? "", for: .studyTime, vr: .TM)
        dataSet.setString(patient.referringPhysicianName ?? "", for: .referringPhysicianName, vr: .PN)
        dataSet.setString(patient.studyID ?? "", for: .studyID, vr: .SH)
        dataSet.setString(patient.accessionNumber ?? "", for: .accessionNumber, vr: .SH)

        // MARK: Presentation Series
        dataSet.setString(Self.modality, for: .modality, vr: .CS)
        dataSet.setString(seriesInstanceUID, for: .seriesInstanceUID, vr: .UI)
        dataSet.setString(String(seriesNumber), for: .seriesNumber, vr: .IS)
        if let seriesDesc = patient.seriesDescription {
            dataSet.setString(seriesDesc, for: .seriesDescription, vr: .LO)
        }

        // MARK: General Equipment
        dataSet.setString(patient.manufacturer ?? "", for: .manufacturer, vr: .LO)

        // MARK: Presentation State Identification
        dataSet.setString(String(state.instanceNumber ?? 1), for: .instanceNumber, vr: .IS)
        dataSet.setString(Self.sanitizeCSLabel(state.presentationLabel), for: .contentLabel, vr: .CS)
        if let desc = state.presentationDescription ?? state.presentationLabel {
            dataSet.setString(desc, for: .contentDescription, vr: .LO)
        }
        let now = Date()
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let comps = utcCalendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: now)
        let creationDate = state.presentationCreationDate ?? DICOMDate(
            year: comps.year ?? 2026,
            month: comps.month ?? 1,
            day: comps.day ?? 1
        )
        let creationTime = state.presentationCreationTime ?? DICOMTime(
            hour: comps.hour ?? 0,
            minute: comps.minute,
            second: comps.second
        )
        dataSet.setString(creationDate.dicomString, for: .presentationCreationDate, vr: .DA)
        dataSet.setString(creationTime.dicomString, for: .presentationCreationTime, vr: .TM)
        dataSet.setString(state.presentationCreatorsName?.dicomString ?? "", for: .contentCreatorName, vr: .PN)

        // MARK: Presentation State Relationship (Referenced Series -> Referenced Instance Sequence)
        if !state.referencedSeries.isEmpty {
            let seriesItems: [SequenceItem] = state.referencedSeries.map { series in
                let instItems: [SequenceItem] = series.referencedImages.map { img in
                    SequenceItem(elements: [
                        DataElement.string(tag: .referencedSOPClassUID, vr: .UI, value: img.sopClassUID),
                        DataElement.string(tag: .referencedSOPInstanceUID, vr: .UI, value: img.sopInstanceUID)
                    ])
                }
                var seriesElements: [DataElement] = [
                    DataElement.string(tag: .seriesInstanceUID, vr: .UI, value: series.seriesInstanceUID)
                ]
                if !instItems.isEmpty {
                    seriesElements.append(Self.sequenceElement(tag: .referencedInstanceSequence, items: instItems))
                }
                return SequenceItem(elements: seriesElements)
            }
            dataSet.setSequence(seriesItems, for: .referencedSeriesSequence)
        }

        // MARK: Waveform Presentation Module (PS3.3 C.11.27)
        if let scale = state.waveformDataDisplayScale {
            dataSet[.waveformDataDisplayScale] = Self.float32Element(tag: .waveformDataDisplayScale, value: scale)
        }
        if let bg = state.waveformDisplayBackgroundCIELabValue, !bg.isEmpty {
            dataSet[.waveformDisplayBackgroundCIELabValue] = DataElement.uint16s(tag: .waveformDisplayBackgroundCIELabValue, values: bg)
        }
        if !state.presentationGroups.isEmpty {
            let groupItems: [SequenceItem] = state.presentationGroups.map { group in
                let channelItems: [SequenceItem] = group.channelDisplays.map { ch in
                    var chElements: [DataElement] = []
                    if let label = ch.channelLabel, !label.isEmpty {
                        chElements.append(DataElement.string(tag: .channelLabel, vr: .SH, value: label))
                    }
                    if let cie = ch.recommendedDisplayCIELabValue, !cie.isEmpty {
                        chElements.append(DataElement.uint16s(tag: .channelRecommendedDisplayCIELabValue, values: cie))
                    }
                    if let pos = ch.channelPosition {
                        chElements.append(Self.float32Element(tag: .channelPosition, value: pos))
                    }
                    if let shading = ch.displayShadingFlag {
                        chElements.append(DataElement.string(tag: .displayShadingFlag, vr: .CS, value: shading.rawValue))
                    }
                    if let frac = ch.fractionalChannelDisplayScale {
                        chElements.append(Self.float32Element(tag: .fractionalChannelDisplayScale, value: frac))
                    }
                    if let absScale = ch.absoluteChannelDisplayScale {
                        chElements.append(Self.float32Element(tag: .absoluteChannelDisplayScale, value: absScale))
                    }
                    if !ch.referencedWaveformChannels.isEmpty {
                        chElements.append(DataElement.uint16s(tag: .referencedWaveformChannels, values: ch.referencedWaveformChannels))
                    }
                    return SequenceItem(elements: chElements)
                }
                var groupElements: [DataElement] = [
                    DataElement.uint16(tag: .presentationGroupNumber, value: group.presentationGroupNumber)
                ]
                if !channelItems.isEmpty {
                    groupElements.append(Self.sequenceElement(tag: .channelDisplaySequence, items: channelItems))
                }
                return SequenceItem(elements: groupElements)
            }
            dataSet.setSequence(groupItems, for: .waveformPresentationGroupSequence)
        }

        // MARK: Waveform Annotation Module (PS3.3 C.10.10)
        if !state.annotations.isEmpty {
            let annItems: [SequenceItem] = state.annotations.map { ann in
                var elems: [DataElement] = [
                    DataElement.uint16(tag: .annotationGroupNumber, value: ann.annotationGroupNumber),
                    DataElement.string(tag: .unformattedTextValue, vr: .ST, value: ann.unformattedTextValue)
                ]
                if !ann.referencedWaveformChannels.isEmpty {
                    elems.append(DataElement.uint16s(tag: .referencedWaveformChannels, values: ann.referencedWaveformChannels))
                }
                if let rangeType = ann.temporalRangeType, !rangeType.isEmpty {
                    elems.append(DataElement.string(tag: .temporalRangeType, vr: .CS, value: rangeType))
                }
                if !ann.referencedSamplePositions.isEmpty {
                    elems.append(DataElement.uint32s(tag: .referencedSamplePositions, values: ann.referencedSamplePositions))
                }
                if !ann.referencedTimeOffsets.isEmpty {
                    let formatted = ann.referencedTimeOffsets.map { String(format: "%.6f", $0) }.joined(separator: "\\")
                    elems.append(DataElement.string(tag: .referencedTimeOffsets, vr: .DS, value: formatted))
                }
                return SequenceItem(elements: elems)
            }
            dataSet.setSequence(annItems, for: .waveformAnnotationSequence)
        }

        if patient.specificCharacterSet == nil {
            dataSet.setUTF8SpecificCharacterSetIfNeeded()
        }
        return dataSet
    }

    public func buildFile(
        from state: WaveformPresentationState,
        patient: PresentationStatePatientContext,
        seriesInstanceUID: String,
        seriesNumber: Int = 5006,
        transferSyntaxUID: String = TransferSyntax.explicitVRLittleEndian.uid
    ) -> DICOMFile {
        let dataSet = buildDataSet(
            from: state,
            patient: patient,
            seriesInstanceUID: seriesInstanceUID,
            seriesNumber: seriesNumber
        )
        let sopClass = state.sopClassUID.isEmpty ? Self.sopClassUID : state.sopClassUID
        return DICOMFile.create(
            dataSet: dataSet,
            sopClassUID: sopClass,
            sopInstanceUID: state.sopInstanceUID,
            transferSyntaxUID: transferSyntaxUID
        ).synchronizingMediaStorageUIDs()
    }

    private static func float32Element(tag: Tag, value: Float) -> DataElement {
        var bits = value.bitPattern.littleEndian
        let data = withUnsafeBytes(of: &bits) { Data($0) }
        return DataElement(tag: tag, vr: .FL, length: UInt32(data.count), valueData: data)
    }

    private static func sequenceElement(tag: Tag, items: [SequenceItem]) -> DataElement {
        let writer = DICOMWriter()
        var payload = Data()
        for item in items {
            payload.append(writer.serializeSequenceItem(item))
        }
        return DataElement(tag: tag, vr: .SQ, length: UInt32(payload.count), valueData: payload, sequenceItems: items)
    }

    private static func sanitizeCSLabel(_ raw: String?) -> String {
        let trimmed = (raw ?? "WAVEFORM_PR").uppercased()
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_ ")
        let filtered = String(trimmed.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
            .trimmingCharacters(in: .whitespaces)
        let prefix = String(filtered.prefix(16)).trimmingCharacters(in: .whitespaces)
        return prefix.isEmpty ? "WAVEFORM_PR" : prefix
    }
}
