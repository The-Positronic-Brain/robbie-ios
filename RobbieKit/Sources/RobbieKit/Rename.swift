import Foundation

/*
 Naming a note at any time. What is still on this phone is renamed here; what the server holds is
 renamed there, online only.
 */

/// The longest name the server takes (`title` in its contracts).
private let noteNameLimit = 500

/// A typed name as it is stored: trimmed, no control characters, nil for none.
public func noteName(_ typed: String) -> String? {
    var kept = String.UnicodeScalarView()
    for scalar in typed.unicodeScalars {
        if scalar.properties.generalCategory != .control { kept.append(scalar) } else { kept.append(" ") }
    }
    var name = String(kept).trimmed
    if name.unicodeScalars.count > noteNameLimit {
        name = String(String.UnicodeScalarView(name.unicodeScalars.prefix(noteNameLimit))).trimmed
    }
    return name.isEmpty ? nil : name
}

/// How the server names a note after a rename.
public struct NoteName: Codable, Sendable, Equatable {
    public var title: String?
    @Default<Defaults.False> public var titleIsAuto: Bool

    private enum CodingKeys: String, CodingKey {
        case title
        case titleIsAuto = "title_is_auto"
    }

    public init(title: String? = nil, titleIsAuto: Bool = false) {
        self.title = title
        self.titleIsAuto = titleIsAuto
    }
}

/// What became of a new name for something this phone made.
public enum LocalRename: Equatable, Sendable {
    /// Changed here; it goes out under the new name.
    case renamed
    /// The server has it, under this id: renaming it is the server's to do.
    case sent(String)
    /// It is on its way under the old name, and cannot be changed until it has arrived.
    case started
    case gone
}

/// Why a name was not saved, in words for the dialog.
public func renameProblem(_ error: Error) -> String {
    if let error = error as? BrainError, !error.isRetryable {
        if error.status == 403 { return "You may read this note but not rename it." }
        if error.status == 404 { return "This note is no longer there, or this server cannot rename notes." }
        return error.errorDescription ?? "The name was not saved."
    }
    return "The name was not saved: the server could not be reached."
}

/// The dialog that is open.
public struct Renaming: Identifiable, Equatable, Sendable {
    public enum Target: Equatable, Sendable {
        case server(String)
        /// A recording or written note still on this phone, by its row.
        case recording(String)
        case written(String)
    }

    /// Which opening of the dialog this is.
    public var id: Int
    public var target: Target
    /// The name it has now, which the field starts with.
    public var current: String
    /// Robbie made that name up.
    public var auto: Bool
    /// Whether several people speak, for a recording that has not started to be sent; else nil.
    public var severalVoices: Bool?
    public var problem: String?
    public var busy = false

    public init(id: Int, target: Target, current: String, auto: Bool = false, severalVoices: Bool? = nil) {
        self.id = id
        self.target = target
        self.current = current
        self.auto = auto
        self.severalVoices = severalVoices
    }
}
