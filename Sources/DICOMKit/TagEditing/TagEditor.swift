// NEMA-verified: 2026a, checked 2026-10-01 — edits go through TagEditRules (D150): --set writes the PS3.6 dictionary VR within the PS3.5 2026a Table 6.2-1 limits, group 0002 refused per PS3.10 7.1, Items/delimiters per PS3.5 7.5, unused groups and Private Creator naming per PS3.5 7.8.1 (D146)
import Foundation
import DICOMCore
import DICOMDictionary

/// Errors for tag-editing operations.
///
/// Adapter errors for missing files, an empty operation list, or failed writes.
/// Checked edits also throw `TagEditRefusal` for invalid selectors or values.
public enum TagEditorError: Error, LocalizedError, Sendable {
    case fileNotFound(String)
    case noOperationsSpecified
    case writeError(String)

    public var errorDescription: String? {
        switch self {
        case .fileNotFound(let path):
            return "File not found: \(path)"
        case .noOperationsSpecified:
            return "No operations specified. Use --set, --delete, --delete-private, or --copy-from"
        case .writeError(let msg):
            return "Write error: \(msg)"
        }
    }
}

/// Core tag-editing engine: parses tag specifiers and applies set / delete /
/// delete-private / copy operations to a `DataSet`.
///
/// Tag names and VRs are resolved through `DataElementDictionary` (the full DICOM
/// data dictionary). Checked edits refuse unresolved specifiers transactionally.
/// Shared by the `dicom-tags` CLI and DICOMStudio so they cannot drift.
/// A parsed flat tag or 1-based nested sequence path (e.g. `0010,0010`,
/// `(0008,1115)[1]/(0008,114A)[2]/(0008,1155)`, or `ReferencedSeriesSequence[1]/SeriesInstanceUID`).
public struct TagPath: Sendable, Equatable, Hashable {
    public struct Segment: Sendable, Equatable, Hashable {
        public let tag: Tag
        /// 1-based sequence item index for intermediate sequence segments; `nil` on the leaf tag.
        public let itemIndexOneBased: Int?

        public init(tag: Tag, itemIndexOneBased: Int? = nil) {
            self.tag = tag
            self.itemIndexOneBased = itemIndexOneBased
        }

        /// Zero-based sequence item index when `itemIndexOneBased` is present and `>= 1`.
        public var itemIndexZeroBased: Int? {
            guard let oneBased = itemIndexOneBased, oneBased >= 1 else { return nil }
            return oneBased - 1
        }
    }

    public let segments: [Segment]

    public init?(segments: [Segment]) {
        guard !segments.isEmpty else { return nil }
        for idx in 0..<(segments.count - 1) {
            guard let oneBased = segments[idx].itemIndexOneBased, oneBased >= 1 else { return nil }
        }
        guard segments.last?.itemIndexOneBased == nil else { return nil }
        self.segments = segments
    }

    /// Non-nil when this path refers to a root-level tag with no enclosing sequence segments.
    public var singleTag: Tag? {
        segments.count == 1 ? segments[0].tag : nil
    }

    /// The leaf tag being modified or deleted.
    public var leafTag: Tag {
        segments[segments.count - 1].tag
    }
}

public struct TagEditor: Sendable {

    public init() {}

    /// Parse a flat tag specifier or 1-based nested sequence path such as
    /// `(0008,1115)[1]/(0008,1150)` or `ReferencedSeriesSequence[1]/SeriesInstanceUID`.
    public func parseTagPath(_ spec: String) -> TagPath? {
        let trimmed = spec.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains("/") && !trimmed.contains("[") {
            guard let tag = parseTagSpecifier(trimmed) else { return nil }
            return TagPath(segments: [TagPath.Segment(tag: tag, itemIndexOneBased: nil)])
        }
        let rawParts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        guard !rawParts.isEmpty else { return nil }
        var segments: [TagPath.Segment] = []
        segments.reserveCapacity(rawParts.count)
        for part in rawParts {
            let token = String(part).trimmingCharacters(in: .whitespaces)
            guard !token.isEmpty else { return nil }
            if let openBracket = token.firstIndex(of: "["), token.hasSuffix("]") {
                let tagPart = String(token[..<openBracket])
                let idxText = String(token[token.index(after: openBracket)..<token.index(before: token.endIndex)])
                guard let tag = parseTagSpecifier(tagPart),
                      let oneBased = Int(idxText), oneBased >= 1 else {
                    return nil
                }
                segments.append(TagPath.Segment(tag: tag, itemIndexOneBased: oneBased))
            } else {
                guard let tag = parseTagSpecifier(token) else { return nil }
                segments.append(TagPath.Segment(tag: tag, itemIndexOneBased: nil))
            }
        }
        return TagPath(segments: segments)
    }

    /// Transactionally set a single tag or nested sequence path in `dataSet` using strict `TagEditRules`.
    public func setValue(_ value: String, at path: TagPath, in dataSet: inout DataSet) throws {
        let spec = "\(formatPath(path))=\(value)"
        _ = try applyCheckedChanges(
            to: &dataSet,
            sets: [spec],
            deletes: [],
            deletePrivate: false,
            sourceDataSet: nil,
            copyTags: [],
            verbose: false,
            dryRun: false
        )
    }

    /// Transactionally delete a single tag or nested sequence path in `dataSet` using strict `TagEditRules`.
    public func delete(at path: TagPath, in dataSet: inout DataSet) throws {
        let spec = formatPath(path)
        _ = try applyCheckedChanges(
            to: &dataSet,
            sets: [],
            deletes: [spec],
            deletePrivate: false,
            sourceDataSet: nil,
            copyTags: [],
            verbose: false,
            dryRun: false
        )
    }

    private func formatPath(_ path: TagPath) -> String {
        path.segments.map { seg in
            let hex = String(format: "(%04X,%04X)", seg.tag.group, seg.tag.element)
            if let idx = seg.itemIndexOneBased {
                return "\(hex)[\(idx)]"
            }
            return hex
        }.joined(separator: "/")
    }

    /// Parse a tag specifier: `PatientName`, `0010,0010`, `(0010,0010)`, or `00100010`.
    /// Returns `nil` for an unresolved name or malformed hex.
    public func parseTagSpecifier(_ spec: String) -> Tag? {
        var t = spec.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("("), t.hasSuffix(")") { t = String(t.dropFirst().dropLast()) }
        if t.contains(",") {
            let parts = t.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts.allSatisfy(Self.isHexWord),
               let g = UInt16(parts[0], radix: 16), let e = UInt16(parts[1], radix: 16) {
                return Tag(group: g, element: e)
            }
        } else if t.utf8.count == 8, t.utf8.allSatisfy(Self.isHex), let v = UInt32(t, radix: 16) {
            return Tag(group: UInt16(v >> 16), element: UInt16(v & 0xFFFF))
        }
        return DataElementDictionary.lookup(keyword: t)?.tag
    }

    /// Parse copy selectors without splitting a numeric GGGG,EEEE pair. Commas
    /// and semicolons separate selectors; numeric pairs may be parenthesized.
    /// Invalid or incomplete selectors are refused instead of becoming a no-op.
    public func parseTagSelectors(_ text: String) throws -> [String] {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }
        var result: [String] = []
        for list in text.components(separatedBy: ";") {
            var parts: [String] = [], token = "", depth = 0
            for character in list {
                if character == "(" { depth += 1 }
                if character == ")" { depth -= 1 }
                guard (0...1).contains(depth) else { throw TagEditRefusal("Invalid copy selector: \(text)") }
                if character == ",", depth == 0 { parts.append(token); token = "" }
                else { token.append(character) }
            }
            guard depth == 0 else { throw TagEditRefusal("Invalid copy selector: \(text)") }
            parts.append(token)
            parts = parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            var index = 0
            while index < parts.count {
                var specifier = parts[index]
                if Self.isHexWord(specifier), index + 1 < parts.count, Self.isHexWord(parts[index + 1]) {
                    specifier += "," + parts[index + 1]
                    index += 1
                }
                guard let tag = parseTagSpecifier(specifier) else {
                    throw TagEditRefusal("Unknown or malformed copy selector: \(String(reflecting: specifier))")
                }
                result.append(String(format: "%04X%04X", tag.group, tag.element))
                index += 1
            }
        }
        return result
    }

    private static func isHex(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...70).contains(byte) || (97...102).contains(byte)
    }

    private static func isHexWord(_ value: String) -> Bool {
        value.utf8.count == 4 && value.utf8.allSatisfy(isHex)
    }

    /// Apply all tag operations to `dataSet`, returning a human-readable
    /// description of each change. Order matches `dicom-tags`: deletes, then
    /// delete-private, then copies, then sets (so `--set` overrides a copied
    /// value). Unknown/invalid specifiers are skipped with a note.
    ///
    /// The ``TagEditRules`` apply (D150): a set writes the PS3.6 dictionary VR (binary
    /// for US, SS, UL, SL, FL, FD) and only a value within the PS3.5 2026a Table 6.2-1
    /// limits of that VR; group 0002 (PS3.10 7.1), Items and delimiters (PS3.5 7.5) and
    /// the groups PS3.5 7.8.1 says shall not be used are not set, deleted or copied.
    /// Here each refused change is skipped with a "(refused: …)" line and the others are
    /// applied; ``applyCheckedChanges(to:sets:deletes:deletePrivate:sourceDataSet:copyTags:verbose:dryRun:)``
    /// instead refuses the whole edit (what `dicom-tags` does).
    ///
    /// - Parameters:
    ///   - copyTags: tag specifiers to copy from `sourceDataSet`; empty means copy
    ///     every tag in the source.
    ///   - verbose: when deleting private tags, list each one instead of a count.
    ///   - dryRun: compute and describe changes without mutating `dataSet`.
    public func applyChanges(
        to dataSet: inout DataSet,
        sets: [String],
        deletes: [String],
        deletePrivate: Bool,
        sourceDataSet: DataSet?,
        copyTags: [String],
        verbose: Bool,
        dryRun: Bool
    ) -> [String] {
        do {
            var working = try normalizedDestination(dataSet)
            let source = try normalizedCopySource(sourceDataSet)
            let lines = try apply(to: &working, sets: sets, deletes: deletes, deletePrivate: deletePrivate,
                                  sourceDataSet: source, copyTags: copyTags, verbose: verbose, strict: false)
            working = try finalEncoding(of: working, allowUTF8Promotion: !changesCharacterSet(sets: sets, deletes: deletes, source: sourceDataSet, copyTags: copyTags))
            if !dryRun { dataSet = working }
            return lines
        } catch {
            return ["EDIT (refused: \(error.localizedDescription))"]
        }
    }

    /// Apply an edit transactionally. Dry runs execute the same validation and
    /// encoding path, but only a successful non-dry run replaces the caller's dataset.
    public func applyCheckedChanges(
        to dataSet: inout DataSet,
        sets: [String],
        deletes: [String],
        deletePrivate: Bool,
        sourceDataSet: DataSet?,
        copyTags: [String],
        verbose: Bool,
        dryRun: Bool
    ) throws -> [String] {
        var working = try normalizedDestination(dataSet)
        let source = try normalizedCopySource(sourceDataSet)
        let lines = try apply(to: &working, sets: sets, deletes: deletes, deletePrivate: deletePrivate,
                              sourceDataSet: source, copyTags: copyTags, verbose: verbose, strict: true)
        working = try finalEncoding(of: working, allowUTF8Promotion: !changesCharacterSet(sets: sets, deletes: deletes, source: sourceDataSet, copyTags: copyTags))
        if !dryRun { dataSet = working }
        return lines
    }

    private func normalizedCopySource(_ source: DataSet?) throws -> DataSet? {
        guard let source else { return nil }
        var normalized = try source.transcodingText()
        // A selector for Specific Character Set refers to the source declaration,
        // not the temporary encoding used while preparing the transaction.
        if let declaration = source[.specificCharacterSet] { normalized[.specificCharacterSet] = declaration }
        else { normalized.remove(tag: .specificCharacterSet) }
        return normalized
    }

    private func normalizedDestination(_ source: DataSet) throws -> DataSet {
        var normalized = try source.transcodingText()
        if let declaration = source[.specificCharacterSet] { normalized[.specificCharacterSet] = declaration }
        else { normalized.remove(tag: .specificCharacterSet) }
        return normalized
    }

    private func changesCharacterSet(sets: [String], deletes: [String], source: DataSet?, copyTags: [String]) -> Bool {
        if deletes.contains(where: { parseTagPath($0)?.singleTag == .specificCharacterSet }) { return true }
        if sets.contains(where: { spec in
            guard let equals = spec.firstIndex(of: "=") else { return false }
            return parseTagPath(String(spec[..<equals]))?.singleTag == .specificCharacterSet
        }) { return true }
        guard let source else { return false }
        return copyTags.isEmpty ? source[.specificCharacterSet] != nil
            : copyTags.contains(where: { parseTagSpecifier($0) == .specificCharacterSet })
    }

    private func finalEncoding(of working: DataSet, allowUTF8Promotion: Bool) throws -> DataSet {
        let declared = working[.specificCharacterSet]?.stringValue
        do {
            var encoded = try working.transcodingText(to: declared ?? "", preservingItemOverrides: true)
            if declared == nil { encoded.remove(tag: .specificCharacterSet) }
            return encoded
        } catch {
            guard allowUTF8Promotion else { throw error }
            // Preserve a compatible original encoding. New text outside its repertoire
            // requires an actual UTF-8 transcode and declaration, never a byte relabel.
            return try working.transcodingText(to: "ISO_IR 192", preservingItemOverrides: true)
        }
    }

    private func apply(
        to dataSet: inout DataSet,
        sets: [String],
        deletes: [String],
        deletePrivate: Bool,
        sourceDataSet: DataSet?,
        copyTags: [String],
        verbose: Bool,
        strict: Bool
    ) throws -> [String] {
        var descriptions: [String] = []
        if strict {
            for spec in deletes {
                guard let path = parseTagPath(spec) else { throw TagEditRefusal("Unknown or malformed tag path: \(specifierDescription(spec))") }
                for seg in path.segments {
                    if let reason = TagEditRules.dataSetRefusal(for: seg.tag) { throw TagEditRefusal(reason) }
                }
            }
            for spec in copyTags {
                guard let tag = parseTagSpecifier(spec) else { throw TagEditRefusal("Unknown or malformed tag: \(specifierDescription(spec))") }
                if let reason = TagEditRules.dataSetRefusal(for: tag) { throw TagEditRefusal(reason) }
            }
            for spec in sets {
                guard let equals = spec.firstIndex(of: "="), let path = parseTagPath(String(spec[..<equals])) else {
                    throw TagEditRefusal("Invalid --set \(specifierDescription(spec)); expected a known TagName=Value, numeric tag, or sequence path")
                }
                for seg in path.segments {
                    if let reason = TagEditRules.dataSetRefusal(for: seg.tag) { throw TagEditRefusal(reason) }
                }
            }
            if !copyTags.isEmpty, sourceDataSet == nil { throw TagEditRefusal("Copy selectors require a source dataset") }
        }
        for spec in deletes {
            guard let path = parseTagPath(spec) else { descriptions.append("DELETE \(spec) (unknown tag, skipped)"); continue }
            if let tag = path.singleTag {
                let label = label(for: tag)
                if tag == .sopClassUID || tag == .sopInstanceUID {
                    let refusal = TagEditRefusal("DELETE \(label): a SOP identity cannot be removed by a tag edit")
                    if strict { throw refusal }
                    descriptions.append("DELETE \(label) (refused: \(refusal.message))")
                } else if let reason = TagEditRules.dataSetRefusal(for: tag) {
                    descriptions.append("DELETE \(label) (refused: \(reason))")
                } else if dataSet[tag] != nil {
                    dataSet.remove(tag: tag); descriptions.append("DELETE \(label)")
                } else {
                    descriptions.append("DELETE \(label) (not present, skipped)")
                }
            } else {
                do {
                    for seg in path.segments {
                        if let reason = TagEditRules.dataSetRefusal(for: seg.tag) {
                            throw TagEditRefusal(reason)
                        }
                    }
                    let removed = try deleteNestedPath(path.segments[...], in: &dataSet)
                    let desc = formatPath(path)
                    descriptions.append(removed ? "DELETE \(desc)" : "DELETE \(desc) (not present, skipped)")
                } catch {
                    if strict { throw error }
                    descriptions.append("DELETE \(formatPath(path)) (refused: \(error.localizedDescription))")
                }
            }
        }
        if deletePrivate {
            let tags = dataSet.tags.filter(\.isOddGroup)
            for tag in tags {
                dataSet.remove(tag: tag)
                if verbose { descriptions.append("DELETE private tag \(label(for: tag))") }
            }
            if !verbose { descriptions.append("DELETE \(tags.count) private tag(s)") }
        }
        if let source = sourceDataSet {
            let tags = copyTags.isEmpty ? source.tags : copyTags.compactMap { parseTagSpecifier($0) }
            for tag in tags {
                guard let element = source[tag] else {
                    if strict { throw TagEditRefusal("COPY \(label(for: tag)): selected tag is absent from the source") }
                    descriptions.append("COPY \(label(for: tag)) (not present, skipped)"); continue
                }
                if let reason = TagEditRules.dataSetRefusal(for: tag) {
                    if strict { throw TagEditRefusal(reason) }
                    descriptions.append("COPY \(label(for: tag)) (refused: \(reason))"); continue
                }
                if tag == .sopClassUID || tag == .sopInstanceUID {
                    let values = DICOMValueRules.values(of: element)
                    guard element.vr == .UI, values.count == 1, let value = values.first,
                          DICOMValueRules.isValidUID(value) else {
                        let refusal = TagEditRefusal("COPY \(label(for: tag)): a SOP identity must contain one valid non-empty UID")
                        if strict { throw refusal }
                        descriptions.append("COPY \(label(for: tag)) (refused: \(refusal.message))"); continue
                    }
                }
                dataSet[tag] = element
                descriptions.append("COPY \(label(for: tag)) = \(element.stringValue ?? "<binary>")")
            }
        }
        // Resolve every US/SS value using the final Pixel Representation, including
        // a value set later in the same command. This also applies to dry runs.
        var context = dataSet
        for spec in sets {
            guard let equals = spec.firstIndex(of: "="),
                  let tag = parseTagSpecifier(String(spec[..<equals])), tag == .pixelRepresentation else { continue }
            let value = String(spec[spec.index(after: equals)...])
            switch TagEditRules.element(tag: tag, vr: .US, text: value) {
            case .success(let element): context[tag] = element
            case .failure(let refusal): if strict { throw refusal }
            }
        }
        for spec in sets {
            guard let equals = spec.firstIndex(of: "=") else {
                descriptions.append("SET \(spec) (invalid format, expected TagName=Value)"); continue
            }
            let tagText = String(spec[..<equals]), value = String(spec[spec.index(after: equals)...])
            guard let path = parseTagPath(tagText) else { descriptions.append("SET \(tagText) (unknown tag, skipped)"); continue }
            if let tag = path.singleTag {
                let label = label(for: tag)
                do {
                    if let reason = TagEditRules.dataSetRefusal(for: tag) { throw TagEditRefusal(reason) }
                    let vr = try TagEditRules.resolvedWriteVR(for: tag, existing: dataSet[tag]?.vr, in: context)
                    let element = try TagEditRules.element(tag: tag, vr: vr, text: value).get()
                    dataSet[tag] = element
                    descriptions.append("SET \(label) = \(value)")
                } catch {
                    if strict { throw error }
                    descriptions.append("SET \(label) (refused: \(error.localizedDescription))")
                }
            } else {
                do {
                    for seg in path.segments {
                        if let reason = TagEditRules.dataSetRefusal(for: seg.tag) { throw TagEditRefusal(reason) }
                    }
                    try setNestedPath(path.segments[...], value: value, context: context, in: &dataSet)
                    descriptions.append("SET \(formatPath(path)) = \(value)")
                } catch {
                    if strict { throw error }
                    descriptions.append("SET \(formatPath(path)) (refused: \(error.localizedDescription))")
                }
            }
        }
        return descriptions
    }

    private func deleteNestedPath(_ segments: ArraySlice<TagPath.Segment>, in dataSet: inout DataSet) throws -> Bool {
        guard let first = segments.first else { return false }
        if segments.count == 1 {
            guard dataSet[first.tag] != nil else { return false }
            dataSet.remove(tag: first.tag)
            return true
        }
        guard let zeroBased = first.itemIndexZeroBased else {
            throw TagEditRefusal("Sequence segment \(label(for: first.tag)) requires a 1-based item index")
        }
        guard var items = dataSet[first.tag]?.sequenceItems else {
            throw TagEditRefusal("Tag \(label(for: first.tag)) is not a sequence or is absent")
        }
        guard items.indices.contains(zeroBased) else {
            throw TagEditRefusal("Sequence \(label(for: first.tag)) has \(items.count) item(s); index [\(zeroBased + 1)] is out of bounds")
        }
        var childDataSet = DataSet(elements: Array(items[zeroBased].elements.values))
        let removed = try deleteNestedPath(segments.dropFirst(), in: &childDataSet)
        if removed {
            let sortedElements = childDataSet.tags.sorted().compactMap { childDataSet[$0] }
            items[zeroBased] = SequenceItem(elements: sortedElements)
            dataSet.setSequence(items, for: first.tag)
        }
        return removed
    }

    private func setNestedPath(
        _ segments: ArraySlice<TagPath.Segment>,
        value: String,
        context: DataSet,
        in dataSet: inout DataSet
    ) throws {
        guard let first = segments.first else { return }
        if segments.count == 1 {
            let vr = try TagEditRules.resolvedWriteVR(for: first.tag, existing: dataSet[first.tag]?.vr, in: context)
            let element = try TagEditRules.element(tag: first.tag, vr: vr, text: value).get()
            dataSet[first.tag] = element
            return
        }
        guard let zeroBased = first.itemIndexZeroBased else {
            throw TagEditRefusal("Sequence segment \(label(for: first.tag)) requires a 1-based item index")
        }
        guard var items = dataSet[first.tag]?.sequenceItems else {
            throw TagEditRefusal("Tag \(label(for: first.tag)) is not a sequence or is absent")
        }
        guard items.indices.contains(zeroBased) else {
            throw TagEditRefusal("Sequence \(label(for: first.tag)) has \(items.count) item(s); index [\(zeroBased + 1)] is out of bounds")
        }
        var childDataSet = DataSet(elements: Array(items[zeroBased].elements.values))
        try setNestedPath(segments.dropFirst(), value: value, context: context, in: &childDataSet)
        let sortedElements = childDataSet.tags.sorted().compactMap { childDataSet[$0] }
        items[zeroBased] = SequenceItem(elements: sortedElements)
        dataSet.setSequence(items, for: first.tag)
    }

    private func specifierDescription(_ text: String) -> String { String(reflecting: text) }

    // MARK: - Helpers

    /// `(GGGG,EEEE) Name` using the PS3.6 name (or "Private Creator", PS3.5 7.8.1) when
    /// known, else just the hex.
    private func label(for tag: Tag) -> String {
        TagEditRules.label(for: tag)
    }
}

// MARK: - Shared console lines

/// Console lines for `dicom-tags` — the single source of truth used by BOTH the
/// CLI and DICOMStudio's Workshop executor, so their output cannot drift.
/// (An earlier app copy printed an unconditional count line and "Saved:" where
/// the CLI prints "Output written to:".)
public enum TagEditConsole {
    /// The change-preview block: one line per change plus the count line,
    /// emitted only under `--verbose` or `--dry-run` (the CLI gate).
    public static func changesBlock(_ changes: [String], verbose: Bool, dryRun: Bool) -> String {
        guard verbose || dryRun else { return "" }
        var out = ""
        for change in changes { out += change + "\n" }
        out += "\(changes.count) change(s) applied.\n"
        return out
    }

    /// The completion line: dry-run notice, or the written-output path.
    public static func completionLine(dryRun: Bool, outputPath: String) -> String {
        dryRun ? "Dry run complete — no files modified.\n"
               : "Output written to: \(outputPath)\n"
    }
}
