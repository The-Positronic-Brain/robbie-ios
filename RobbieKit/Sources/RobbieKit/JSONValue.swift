import Crypto
import Foundation

/**
 Any JSON value, kept as JSON.

 A queued command's payload is hashed when it is queued and sent, byte for byte, later. A typed
 model would re-encode it at send time, and any re-encoding could change a key's order or a
 number's spelling and break the digest the server checks. So the payload stays a tree of
 values from the moment it is built.
 */
public enum JSONValue: Codable, Sendable, Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case null
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .null: try container.encodeNil()
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    /// The string inside, if this is one.
    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    /// A string's text, or a number or boolean as written: Kotlin's `JsonPrimitive.content`.
    public var content: String? {
        switch self {
        case .string(let value): return value
        case .number(let value): return canonicalNumber(value)
        case .bool(let value): return value ? "true" : "false"
        case .null, .array, .object: return nil
        }
    }

    public var arrayValue: [JSONValue]? {
        if case .array(let items) = self { return items }
        return nil
    }

    public subscript(key: String) -> JSONValue? {
        if case .object(let members) = self { return members[key] }
        return nil
    }
}

/**
 `payload_hash` for a queued command (spec §10.4).

 Has to match `canonicalize` in `packages/domain/src/hashing.ts` byte for byte, or every queued
 command is refused on arrival:

   - object keys sorted, recursively, by UTF-16 code unit (what `Array.prototype.sort` does);
   - no whitespace;
   - arrays in their own order;
   - strings escaped exactly as `JSON.stringify` escapes them.

 `CommandHashTests` pins vectors produced by the server's own function; Android pins the same.
 */
public func canonicalJSON(_ value: JSONValue) -> String {
    switch value {
    case .null: return "null"
    case .bool(let b): return b ? "true" : "false"
    case .number(let n): return canonicalNumber(n)
    case .string(let s): return quoteJSON(s)
    case .array(let items): return "[" + items.map(canonicalJSON).joined(separator: ",") + "]"
    case .object(let members):
        let keys = members.keys.sorted { Array($0.utf16).lexicographicallyPrecedes(Array($1.utf16)) }
        return "{" + keys.map { quoteJSON($0) + ":" + canonicalJSON(members[$0]!) }.joined(separator: ",") + "}"
    }
}

public func hashPayload(_ value: JSONValue) -> String {
    sha256Of(Data(canonicalJSON(value).utf8))
}

/// Integers as integers, the way JavaScript prints them. Payloads here carry no fractions.
private func canonicalNumber(_ n: Double) -> String {
    if n.isFinite, n == n.rounded(), abs(n) < 1e15 { return String(Int64(n)) }
    return n.isFinite ? String(n) : "null"
}

/// `JSON.stringify` for a string: `"` and `\` escaped, the five short escapes, other control
/// characters as `\u00XX`, everything else (accents, dashes, emoji) written as itself.
private func quoteJSON(_ s: String) -> String {
    var out = "\""
    for unit in s.unicodeScalars {
        switch unit {
        case "\"": out += "\\\""
        case "\\": out += "\\\\"
        case "\n": out += "\\n"
        case "\r": out += "\\r"
        case "\t": out += "\\t"
        case "\u{08}": out += "\\b"
        case "\u{0C}": out += "\\f"
        default:
            if unit.value < 0x20 {
                out += String(format: "\\u%04x", unit.value)
            } else {
                out.unicodeScalars.append(unit)
            }
        }
    }
    return out + "\""
}
