import Foundation

/*
 Android records Opus in an Ogg container, which iOS does not play. The same Opus packets in a
 CAF container it does, so a downloaded recording is rewrapped, not re-encoded.
 */

/// A recording in a form the phone's player takes, with the file extension that says which.
public struct PlayableAudio: Sendable, Equatable {
    public var data: Data
    public var fileExtension: String
}

/// Nil when this phone cannot play that format.
public func playableAudio(_ data: Data) -> PlayableAudio? {
    let head = [UInt8](data.prefix(12))
    func has(_ text: String, at offset: Int) -> Bool {
        let wanted = Array(text.utf8)
        return head.count >= offset + wanted.count && Array(head[offset..<(offset + wanted.count)]) == wanted
    }
    if has("OggS", at: 0) { return cafFromOggOpus(data).map { PlayableAudio(data: $0, fileExtension: "caf") } }
    if has("ftyp", at: 4) { return PlayableAudio(data: data, fileExtension: "m4a") }
    if has("RIFF", at: 0) { return PlayableAudio(data: data, fileExtension: "wav") }
    if has("caff", at: 0) { return PlayableAudio(data: data, fileExtension: "caf") }
    if has("ID3", at: 0) || (head.count > 1 && head[0] == 0xFF && head[1] & 0xE0 == 0xE0) {
        return PlayableAudio(data: data, fileExtension: "mp3")
    }
    return nil
}

/// The packets of the first logical stream. A file cut short gives what is whole.
private func oggPackets(_ bytes: [UInt8]) -> (packets: [[UInt8]], lastGranule: Int64) {
    var packets: [[UInt8]] = []
    var partial: [UInt8] = []
    var serial: [UInt8]?
    var lastGranule: Int64 = 0
    var at = 0
    while at + 27 <= bytes.count, Array(bytes[at..<(at + 4)]) == Array("OggS".utf8) {
        let segments = Int(bytes[at + 26])
        let table = at + 27
        guard table + segments <= bytes.count else { break }
        let lacing = bytes[table..<(table + segments)].map(Int.init)
        var body = table + segments
        let next = body + lacing.reduce(0, +)
        guard next <= bytes.count else { break }
        let stream = Array(bytes[(at + 14)..<(at + 18)])
        if serial == nil { serial = stream }
        if stream == serial {
            var granule: UInt64 = 0
            for i in (0..<8).reversed() { granule = granule << 8 | UInt64(bytes[at + 6 + i]) }
            // All ones: no packet ends on this page.
            if granule != UInt64.max { lastGranule = Int64(bitPattern: granule) }
            for length in lacing {
                partial += bytes[body..<(body + length)]
                body += length
                if length < 255 {
                    packets.append(partial)
                    partial = []
                }
            }
        }
        at = next
    }
    return (packets, lastGranule)
}

/// Samples at 48 kHz that one Opus packet decodes to (RFC 6716, the TOC byte).
private func opusFrames(_ packet: [UInt8]) -> Int {
    guard let toc = packet.first else { return 0 }
    let config = Int(toc >> 3)
    let size: Int
    if config < 12 {
        size = [480, 960, 1920, 2880][config % 4]
    } else if config < 16 {
        size = [480, 960][config % 2]
    } else {
        size = [120, 240, 480, 960][config % 4]
    }
    switch toc & 3 {
    case 0: return size
    case 1, 2: return size * 2
    default: return packet.count > 1 ? size * Int(packet[1] & 0x3F) : 0
    }
}

private func big(_ value: UInt64, _ count: Int) -> [UInt8] {
    (0..<count).reversed().map { UInt8(truncatingIfNeeded: value >> (8 * UInt64($0))) }
}

/// A CAF variable-length integer: seven bits a byte, the high bit saying another follows.
private func variable(_ value: Int) -> [UInt8] {
    var out = [UInt8(value & 0x7F)]
    var rest = value >> 7
    while rest > 0 {
        out.insert(UInt8(rest & 0x7F) | 0x80, at: 0)
        rest >>= 7
    }
    return out
}

public func cafFromOggOpus(_ data: Data) -> Data? {
    let (all, lastGranule) = oggPackets([UInt8](data))
    guard all.count > 2, all[0].count >= 19, Array(all[0].prefix(8)) == Array("OpusHead".utf8) else { return nil }
    let channels = Int(all[0][9])
    // More than two needs a channel map the player would have to be told about.
    guard channels == 1 || channels == 2 else { return nil }
    let preSkip = Int(all[0][10]) | Int(all[0][11]) << 8
    let packets = all.dropFirst(2).filter { !$0.isEmpty }
    let frames = packets.map(opusFrames)
    guard let first = frames.first, first > 0 else { return nil }
    let constant = frames.allSatisfy { $0 == first }
    let total = frames.reduce(0, +)
    let end = lastGranule > 0 ? min(Int(lastGranule), total) : total
    let valid = max(end - preSkip, 0)

    var table: [UInt8] = []
    for (index, packet) in packets.enumerated() {
        table += variable(packet.count)
        if !constant { table += variable(frames[index]) }
    }

    var out = Array("caff".utf8) + big(1, 2) + big(0, 2)
    func chunk(_ type: String, _ body: [UInt8]) {
        out += Array(type.utf8)
        out += big(UInt64(body.count), 8)
        out += body
    }
    var description = big(Double(48_000).bitPattern, 8) + Array("opus".utf8)
    for field in [0, 0, constant ? first : 0, channels, 0] { description += big(UInt64(field), 4) }
    chunk("desc", description)

    var header = big(UInt64(packets.count), 8) + big(UInt64(valid), 8)
    header += big(UInt64(preSkip), 4) + big(UInt64(max(total - preSkip - valid, 0)), 4)
    chunk("pakt", header + table)

    var audio = big(0, 4)
    for packet in packets { audio += packet }
    chunk("data", audio)
    return Data(out)
}
