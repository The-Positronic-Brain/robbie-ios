import Foundation

/*
 The pairing QR the web app shows:
 robbie://pair?v=1&server=<percent-encoded origin>&code=<percent-encoded code>

 Anyone can print a QR code, so everything here is refused unless it is exactly that shape.
 Nothing in it is acted on until the person has read the server's address and confirmed.
 */

public struct PairingQr: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    /// An http(s) origin, lower-cased: scheme, host and optional port, nothing else.
    public let server: String
    public let host: String
    /// A secret: it is left out of every description.
    public let code: String

    public var isHttps: Bool { server.hasPrefix("https://") }
    public var description: String { "PairingQr(server=\(server), code=hidden)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["server": server]) }
}

public enum PairingScan: Sendable, Equatable {
    case valid(PairingQr)
    /// A Robbie pairing code of a version this app does not know.
    case newerVersion
    case notRobbie
}

private let prefix = "robbie://pair?"
private let maxPayload = 1024

private func whole(_ text: String, _ pattern: String) -> Bool {
    text.range(of: "\\A(?:\(pattern))\\z", options: .regularExpression) != nil
}

public func parsePairingQr(_ text: String) -> PairingScan {
    if text.utf16.count > maxPayload || !text.hasPrefix(prefix) { return .notRobbie }
    if !text.unicodeScalars.allSatisfy({ $0.value >= 0x21 && $0.value <= 0x7e && $0 != "#" }) { return .notRobbie }

    var values: [String: String] = [:]
    for part in text.dropFirst(prefix.count).split(separator: "&", omittingEmptySubsequences: false) {
        let equals = part.firstIndex(of: "=")
        let name = equals.map { String(part[part.startIndex..<$0]) } ?? ""
        let value = equals.map { String(part[part.index(after: $0)...]) } ?? String(part)
        // Names are compared as written, so an encoded spelling of one is not a second way in.
        if values.updateValue(value, forKey: name) != nil { return .notRobbie }
    }
    guard let version = values["v"] else { return .notRobbie }
    if version != "1" {
        let number = !version.isEmpty && version.allSatisfy { "0123456789".contains($0) }
        return number ? .newerVersion : .notRobbie
    }
    if Set(values.keys) != ["v", "server", "code"] { return .notRobbie }

    guard let server = decodeOnce(values["server"]!), let code = decodeOnce(values["code"]!) else { return .notRobbie }
    if !whole(code, "(?i)[0-9A-HJKMNP-TV-Z]{5}(?:-?[0-9A-HJKMNP-TV-Z]{5}){3}") { return .notRobbie }

    let lower = server.lowercased()
    guard whole(lower, "https?://(\\[[0-9a-f:.]+\\]|[a-z0-9.-]+)(:[0-9]{1,5})?") else { return .notRobbie }
    let scheme = lower.hasPrefix("https://") ? "https" : "http"
    var host = String(lower.dropFirst(scheme.count + 3))
    var port = ""
    if let colon = host.lastIndex(of: ":"), !host[colon...].contains("]") {
        port = String(host[host.index(after: colon)...])
        host = String(host[host.startIndex..<colon])
    }
    if !validHost(host) { return .notRobbie }
    var normalized = "\(scheme)://\(host)"
    if !port.isEmpty {
        guard let number = Int(port), (1...65535).contains(number) else { return .notRobbie }
        normalized += ":\(number)"
    }
    let bare = host.hasPrefix("[") ? String(host.dropFirst().dropLast()) : host
    return .valid(PairingQr(server: normalized, host: bare, code: code))
}

/// Percent-decoding, once. Nil on a broken escape or anything that is not plain ASCII after it.
private func decodeOnce(_ value: String) -> String? {
    let bytes = Array(value.utf8)
    var out = String.UnicodeScalarView()
    var i = 0
    while i < bytes.count {
        if bytes[i] == UInt8(ascii: "%") {
            if i + 2 >= bytes.count { return nil }
            guard let high = Character(Unicode.Scalar(bytes[i + 1])).hexDigitValue,
                  let low = Character(Unicode.Scalar(bytes[i + 2])).hexDigitValue else { return nil }
            let decoded = UInt8(high * 16 + low)
            // A second layer of encoding, spaces and control characters have no business here.
            if decoded < 0x21 || decoded > 0x7e || decoded == UInt8(ascii: "%") { return nil }
            out.append(Unicode.Scalar(decoded))
            i += 3
        } else {
            out.append(Unicode.Scalar(bytes[i]))
            i += 1
        }
    }
    return String(out)
}

private func validHost(_ host: String) -> Bool {
    // IPv6: the characters are already restricted; a malformed one is refused on use.
    if host.hasPrefix("[") { return host.contains(":") }
    if host.count > 253 { return false }
    let labels = host.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
    if !labels.allSatisfy({ whole($0, "[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?") }) { return false }
    // A numeric host must be an ordinary dotted quad: 2130706433 would be shown as one thing
    // and reached as another.
    let last = labels[labels.count - 1]
    let numeric = last.allSatisfy { "0123456789".contains($0) } || last.hasPrefix("0x")
    return !numeric || (labels.count == 4 && labels.allSatisfy {
        whole($0, "25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9]")
    })
}

/**
 Why `address` cannot be used by this build, or nil. `cleartextAllowed` is the app's own network
 policy: release builds refuse plain http.
 */
public func insecureServerProblem(_ address: String, cleartextAllowed: (String) -> Bool) -> String? {
    let trimmed = address.trimmed
    if !trimmed.lowercased().hasPrefix("http://") { return nil }
    var authority = String(trimmed.dropFirst("http://".count).prefix { $0 != "/" })
    if let at = authority.lastIndex(of: "@") { authority = String(authority[authority.index(after: at)...]) }
    let host = authority.hasPrefix("[")
        ? String(authority.dropFirst().prefix { $0 != "]" })
        : String(authority.prefix { $0 != ":" })
    if cleartextAllowed(host) { return nil }
    return "This app only connects over https, and this address starts with http. "
        + "Ask whoever runs the server for its https address."
}

/// An address as a person types it: without a scheme it means https.
public func typedServerAddress(_ typed: String) -> String {
    let address = typed.trimmed
    return address.isEmpty || address.contains("://") ? address : "https://\(address)"
}
