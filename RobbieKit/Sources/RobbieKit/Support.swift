import Foundation

/// A field the server may leave out, read as `D.value`. The wire types lean on this the way the
/// Android ones lean on Kotlin's default arguments.
public protocol DefaultValue {
    associatedtype Value: Codable & Sendable & Equatable
    static var value: Value { get }
}

@propertyWrapper
public struct Default<D: DefaultValue>: Codable, Sendable, Equatable {
    public var wrappedValue: D.Value

    public init(wrappedValue: D.Value) { self.wrappedValue = wrappedValue }
    public init() { self.wrappedValue = D.value }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        wrappedValue = container.decodeNil() ? D.value : try container.decode(D.Value.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wrappedValue)
    }
}

extension KeyedDecodingContainer {
    public func decode<D>(_ type: Default<D>.Type, forKey key: Key) throws -> Default<D> {
        try decodeIfPresent(type, forKey: key) ?? Default<D>()
    }
}

public enum Defaults {
    public struct False: DefaultValue { public static var value: Bool { false } }
    public struct True: DefaultValue { public static var value: Bool { true } }
    public struct Zero: DefaultValue { public static var value: Int { 0 } }
    public struct Four: DefaultValue { public static var value: Int { 4 } }
    public struct Empty: DefaultValue { public static var value: String { "" } }
    public struct Active: DefaultValue { public static var value: String { "active" } }
    public struct Accepted: DefaultValue { public static var value: String { "accepted" } }
    public struct Proposed: DefaultValue { public static var value: String { "proposed" } }
    public struct Question: DefaultValue { public static var value: String { "question" } }
    public struct Open: DefaultValue { public static var value: String { "open" } }
    public struct Draft: DefaultValue { public static var value: String { "draft" } }
    public struct Text: DefaultValue { public static var value: String { "text" } }
    public struct Available: DefaultValue { public static var value: String { "available" } }
    public struct Internal: DefaultValue { public static var value: String { "internal" } }
    public struct Normal: DefaultValue { public static var value: String { "normal" } }
    public struct Utc: DefaultValue { public static var value: String { "UTC" } }
    public struct Project: DefaultValue { public static var value: String { "project" } }
    public struct Reader: DefaultValue { public static var value: String { "reader" } }
    public struct List<E: Codable & Sendable & Equatable>: DefaultValue {
        public static var value: [E] { [] }
    }
}

/// A number the server may send as text: a Postgres `count(*)` or bigint.
public struct FlexibleInt: Codable, Sendable, Equatable {
    public let value: Int64?

    public init(_ value: Int64?) { self.value = value }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let number = try? container.decode(Int64.self) {
            value = number
        } else if let text = try? container.decode(String.self) {
            value = Int64(text)
        } else {
            value = nil
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let value { try container.encode(value) } else { try container.encodeNil() }
    }
}

// MARK: - Timestamps

/// An ISO-8601 instant as the server writes it, with or without a fraction of a second.
public func parseInstant(_ text: String?) -> Date? {
    guard let text else { return nil }
    let scalars = Array(text.utf8)
    func number(_ from: Int, _ count: Int) -> Int? {
        guard from + count <= scalars.count else { return nil }
        var value = 0
        for i in from..<(from + count) {
            guard scalars[i] >= 48, scalars[i] <= 57 else { return nil }
            value = value * 10 + Int(scalars[i] - 48)
        }
        return value
    }
    func mark(_ at: Int, _ character: Character) -> Bool {
        at < scalars.count && scalars[at] == character.asciiValue
    }
    guard let year = number(0, 4), mark(4, "-"), let month = number(5, 2), mark(7, "-"),
          let day = number(8, 2), mark(10, "T"), let hour = number(11, 2), mark(13, ":"),
          let minute = number(14, 2), mark(16, ":"), let second = number(17, 2),
          (1...12).contains(month), (1...31).contains(day), hour < 24, minute < 60, second < 61
    else { return nil }
    var at = 19
    var fraction = 0.0
    if mark(at, ".") {
        at += 1
        var scale = 0.1
        while let digit = number(at, 1) {
            fraction += Double(digit) * scale
            scale /= 10
            at += 1
        }
    }
    var offset = 0
    if mark(at, "Z") {
        at += 1
    } else if mark(at, "+") || mark(at, "-") {
        guard let hours = number(at + 1, 2), mark(at + 3, ":"), let minutes = number(at + 4, 2)
        else { return nil }
        offset = (hours * 3600 + minutes * 60) * (mark(at, "+") ? 1 : -1)
        at += 6
    } else {
        return nil
    }
    guard at == scalars.count else { return nil }

    // Days from 1970-01-01 in the proleptic Gregorian calendar.
    let y = month <= 2 ? year - 1 : year
    let era = y / 400
    let yoe = y - era * 400
    let doy = (153 * ((month + 9) % 12) + 2) / 5 + day - 1
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
    let days = era * 146_097 + doe - 719_468
    let seconds = days * 86_400 + hour * 3600 + minute * 60 + second - offset
    return Date(timeIntervalSince1970: Double(seconds) + fraction)
}

public func epochMillis(_ date: Date) -> Int64 {
    Int64((date.timeIntervalSince1970 * 1000).rounded())
}

/// Epoch millis, or 0 for a timestamp this build cannot read, which sorts it last.
public func epochMillis(of iso: String) -> Int64 {
    parseInstant(iso).map(epochMillis) ?? 0
}

/// The same spelling as Java's `Instant.toString()` for a whole number of milliseconds.
public func isoInstant(millis: Int64) -> String {
    let seconds = millis >= 0 ? millis / 1000 : (millis - 999) / 1000
    let rest = millis - seconds * 1000
    let days = seconds >= 0 ? seconds / 86_400 : (seconds - 86_399) / 86_400
    let inDay = seconds - days * 86_400
    let z = days + 719_468
    let era = z / 146_097
    let doe = z - era * 146_097
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
    let mp = (5 * doy + 2) / 153
    let day = doy - (153 * mp + 2) / 5 + 1
    let month = mp < 10 ? mp + 3 : mp - 9
    let year = yoe + era * 400 + (month <= 2 ? 1 : 0)
    func pad(_ value: Int64, _ width: Int) -> String {
        let text = String(value)
        return String(repeating: "0", count: max(0, width - text.count)) + text
    }
    let fraction = rest == 0 ? "" : "." + pad(rest, 3)
    return "\(pad(year, 4))-\(pad(month, 2))-\(pad(day, 2))T\(pad(inDay / 3600, 2)):"
        + "\(pad(inDay / 60 % 60, 2)):\(pad(inDay % 60, 2))\(fraction)Z"
}

// MARK: - Text

/**
 Whether `text` contains `query`, ignoring case and accents.

 People type "reunion" for "reunión" on a phone keyboard. A filter that misses that makes a
 claim look gone when it is only spelled with an accent. A blank query matches everything.
 */
public func containsFolded(_ text: String, _ query: String) -> Bool {
    let needle = folded(query.trimmed)
    return needle.isEmpty || folded(text).contains(needle)
}

private func folded(_ text: String) -> String {
    var out = String.UnicodeScalarView()
    for scalar in text.decomposedStringWithCanonicalMapping.unicodeScalars {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: continue
        default: out.append(scalar)
        }
    }
    return String(out).lowercased()
}

extension String {
    /// Kotlin's `trim()`.
    public var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var isBlank: Bool { allSatisfy(\.isWhitespace) }
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

extension Sequence {
    /// The first of each key, in order.
    func distinct<Key: Hashable>(by key: (Element) -> Key) -> [Element] {
        var seen = Set<Key>()
        return filter { seen.insert(key($0)).inserted }
    }
}

// MARK: - Coordination

/// A mutex that may be held across suspension points, which an actor on its own is not.
public actor AsyncLock {
    private var held = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init() {}

    public func lock() async {
        if !held {
            held = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    public func unlock() {
        if waiters.isEmpty { held = false } else { waiters.removeFirst().resume() }
    }

    public nonisolated func withLock<T>(_ body: () async throws -> T) async rethrows -> T {
        await lock()
        do {
            let result = try await body()
            await unlock()
            return result
        } catch {
            await unlock()
            throw error
        }
    }
}
