import Foundation

/*
 The voices of a recording. A diarizer calls them `speaker_1`; a person reads "Voice 1" and may
 give them names. Only what is shown changes: what is stored and sent is the label itself.
 */

private let labelPrefix = "speaker_"
/// The longest name the server takes for a speaker.
private let voiceNameLimit = 100
/// The most lines the server takes in one correction.
public let correctionLineLimit = 500

/// The number in a diarizer's label (`^speaker_(\d+)$`), nil for a name a person typed.
private func voiceNumber(_ label: String) -> String? {
    guard label.hasPrefix(labelPrefix) else { return nil }
    let digits = label.dropFirst(labelPrefix.count)
    return !digits.isEmpty && digits.allSatisfy { $0.isASCII && $0.isNumber } ? String(digits) : nil
}

public func isUnnamedVoice(_ label: String) -> Bool { voiceNumber(label) != nil }

/// A speaker label as it is shown, everywhere.
public func voiceName(_ label: String) -> String {
    voiceNumber(label).map { "Voice \($0)" } ?? label
}

private func wholeWords(_ pattern: String) -> NSRegularExpression? {
    try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}_])(?:\(pattern))(?![\\p{L}\\p{N}_])")
}

/// A claim's statement as it is shown: a whole-word `speaker_N` in it reads "Voice N".
public func spokenVoices(_ statement: String) -> String {
    guard statement.contains(labelPrefix), let regex = wholeWords("speaker_([0-9]+)") else { return statement }
    return regex.stringByReplacingMatches(
        in: statement, range: NSRange(statement.startIndex..., in: statement), withTemplate: "Voice $1"
    )
}

/// The voices a statement speaks of that have no name, as shown, each once.
public func unnamedVoices(in statement: String) -> [String] {
    guard let regex = wholeWords("(?:speaker_|Voice )([0-9]+)") else { return [] }
    var found: [String] = []
    for match in regex.matches(in: statement, range: NSRange(statement.startIndex..., in: statement)) {
        guard let number = Range(match.range(at: 1), in: statement) else { continue }
        let voice = "Voice \(statement[number])"
        if !found.contains(voice) { found.append(voice) }
    }
    return found
}

/// The quiet line under a proposal, nil when it names everybody.
public func namelessLine(_ statement: String) -> String? {
    let voices = unnamedVoices(in: statement)
    guard let last = voices.last else { return nil }
    if voices.count == 1 { return "\(last) has no name yet." }
    return "\(voices.dropLast().joined(separator: ", ")) and \(last) have no name yet."
}

/// One voice of a note.
public struct NoteVoice: Identifiable, Equatable, Sendable {
    /// As stored.
    public var label: String
    /// The longest thing it says, to know the person by.
    public var longest: TranscriptSegment

    public var id: String { label }
    public var shown: String { voiceName(label) }
    public var unnamed: Bool { isUnnamedVoice(label) }
}

/// The voices of a transcript, in order of first appearance.
public func noteVoices(_ lines: [TranscriptSegment]) -> [NoteVoice] {
    var voices: [NoteVoice] = []
    var places: [String: Int] = [:]
    for line in lines {
        guard let label = line.speaker, !label.isEmpty else { continue }
        if let place = places[label] {
            if line.content.count > voices[place].longest.content.count { voices[place].longest = line }
        } else {
            places[label] = voices.count
            voices.append(NoteVoice(label: label, longest: line))
        }
    }
    return voices
}

public func hasUnnamedVoice(_ lines: [TranscriptSegment]) -> Bool {
    lines.contains { $0.speaker.map(isUnnamedVoice) == true }
}

/// A typed name as it is stored: trimmed, no control characters, not too long.
private func cleanVoiceName(_ typed: String) -> String {
    let scalars = typed.unicodeScalars.map { $0.properties.generalCategory == .control ? " " : $0 }
    let name = String(String.UnicodeScalarView(scalars)).trimmed
    return String(String.UnicodeScalarView(name.unicodeScalars.prefix(voiceNameLimit))).trimmed
}

/**
 What to store for a speaker typed by a person. "Voice 2", when the note has a `speaker_2`, means
 that voice and not somebody called so.
 */
public func storedSpeaker(_ typed: String, among lines: [TranscriptSegment]) -> String {
    let meant = lines.lazy.compactMap(\.speaker).first { isUnnamedVoice($0) && voiceName($0) == typed }
    return meant ?? typed
}

/**
 Every line of each voice given another name, with the speaker alone: the words are left as they
 are. `names` goes by stored label; an empty name leaves that voice as it is.
 */
public func voicePatches(_ lines: [TranscriptSegment], _ names: [String: String]) -> [TranscriptPatch] {
    lines.compactMap { line in
        guard let label = line.speaker, let typed = names[label] else { return nil }
        let name = cleanVoiceName(typed)
        if name.isEmpty || name == voiceName(label) { return nil }
        let speaker = storedSpeaker(name, among: lines)
        return speaker == label ? nil : TranscriptPatch(id: line.id, speaker: speaker)
    }
}

/// A correction cut into requests the server takes.
public func correctionBatches(_ patches: [TranscriptPatch]) -> [[TranscriptPatch]] {
    stride(from: 0, to: patches.count, by: correctionLineLimit).map {
        Array(patches[$0..<min($0 + correctionLineLimit, patches.count)])
    }
}

/**
 A transcript with the corrections of it that are still waiting on this phone, in the order they
 were made. Without this a copy fetched from the server would hide them, and the next correction
 would be made from labels that are about to change.
 */
public func withQueuedCorrections(
    _ lines: [TranscriptSegment], _ commands: [PendingCommand], evidenceId: String
) -> [TranscriptSegment] {
    commands.reduce(lines) { current, command in
        guard command.commandType == "transcript.correct", command.state == .pending,
              case .object(let payload) = command.payload, payload["evidence_id"]?.stringValue == evidenceId,
              case .array(let segments) = payload["segments"] else { return current }
        let patches = segments.compactMap { segment -> TranscriptPatch? in
            guard case .object(let fields) = segment, let id = fields["id"]?.stringValue else { return nil }
            return TranscriptPatch(
                id: id, content: fields["content"]?.stringValue, speaker: fields["speaker"]?.stringValue
            )
        }
        return applyCorrection(current, patches)
    }
}
