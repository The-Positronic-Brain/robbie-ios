import Foundation

/// One line of a transcript as it is being corrected (§3.9). An empty speaker means no label.
public struct TranscriptEdit: Sendable, Equatable {
    public var content: String
    public var speaker: String

    public init(content: String, speaker: String) {
        self.content = content
        self.speaker = speaker
    }
}

/**
 Which lines a correction should send: unchanged lines are omitted, both fields are compared
 trimmed, and an emptied line is dropped rather than sent (the server refuses the whole request).
 */
public func transcriptPatches(_ lines: [TranscriptSegment], _ edits: [String: TranscriptEdit]) -> [TranscriptPatch] {
    lines.compactMap { line in
        guard let edit = edits[line.id] else { return nil }
        let content = edit.content.trimmed
        let speaker = edit.speaker.trimmed
        if content.isEmpty { return nil }
        if content == line.content && speaker == (line.speaker ?? "") { return nil }
        return TranscriptPatch(id: line.id, content: content, speaker: speaker)
    }
}

/// The lines a person has blanked, which the server would refuse.
public func emptied(_ lines: [TranscriptSegment], _ edits: [String: TranscriptEdit]) -> [String] {
    lines.filter { edits[$0.id]?.content.isBlank == true }.map(\.id)
}

/// What a correction does to a transcript, applied to a local copy: the server's own rule.
public func applyCorrection(_ segments: [TranscriptSegment], _ patches: [TranscriptPatch]) -> [TranscriptSegment] {
    let byId = Dictionary(patches.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
    return segments.map { line in
        guard let patch = byId[line.id] else { return line }
        let nextContent = patch.content ?? line.content
        let nextSpeaker: String?
        if let speaker = patch.speaker {
            nextSpeaker = speaker.isBlank ? nil : speaker
        } else {
            nextSpeaker = line.speaker
        }
        if nextContent == line.content && nextSpeaker == line.speaker { return line }

        // Captured on the first correction and never overwritten.
        let edited = line.editedAt != nil
        let machineContent = edited ? line.originalContent ?? line.content : line.content
        let machineSpeaker = edited ? line.originalSpeaker : line.speaker

        var next = line
        if nextContent == machineContent && nextSpeaker == machineSpeaker {
            next.content = machineContent
            next.speaker = machineSpeaker
            next.originalContent = nil
            next.originalSpeaker = nil
            next.editedAt = nil
        } else {
            next.content = nextContent
            next.speaker = nextSpeaker
            next.originalContent = machineContent
            next.originalSpeaker = machineSpeaker
            next.editedAt = isoInstant(millis: epochMillis(Date()))
        }
        return next
    }
}
