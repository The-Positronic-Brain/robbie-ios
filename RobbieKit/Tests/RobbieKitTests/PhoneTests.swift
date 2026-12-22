import Foundation
import XCTest
@testable import RobbieKit

final class PhoneTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private let now = parseInstant("2026-03-10T12:00:00Z")!

    func testDurationsAndStates() {
        XCTAssertEqual(formatDuration(0), "0:00")
        XCTAssertEqual(formatDuration(65_900), "1:05")
        XCTAssertEqual(formatDuration(-5), "0:00")
        XCTAssertEqual(stateLabel("stored"), "Waiting to transcribe")
        XCTAssertEqual(stateLabel("indexed"), "Transcribed")
        XCTAssertEqual(stateLabel("odd"), "odd")
    }

    func testDays() {
        XCTAssertEqual(dayLabel("2026-03-10T00:10:00Z", now: now, timeZone: utc), "Today")
        XCTAssertEqual(dayLabel("2026-03-09T23:00:00Z", now: now, timeZone: utc), "Yesterday")
        XCTAssertEqual(dayLabel("2026-03-02T08:00:00Z", now: now, timeZone: utc), "Monday 2 March")
        XCTAssertEqual(dayLabel("nonsense", now: now, timeZone: utc), "Earlier")
        XCTAssertEqual(timeLabel("2026-03-02T08:05:00Z", timeZone: utc), "08:05")
    }

    func testRelativeAndDue() {
        XCTAssertEqual(relativeLabel("2026-03-10T11:59:40Z", now: now, timeZone: utc), "just now")
        XCTAssertEqual(relativeLabel("2026-03-10T11:56:00Z", now: now, timeZone: utc), "4 min ago")
        XCTAssertEqual(relativeLabel("2026-03-09T11:00:00Z", now: now, timeZone: utc), "yesterday")
        XCTAssertEqual(relativeLabel("2026-03-07T11:00:00Z", now: now, timeZone: utc), "3 days ago")
        XCTAssertEqual(dueLabel("2026-03-09T23:00:00Z", now: now, timeZone: utc), "Overdue")
        XCTAssertEqual(dueLabel("2026-03-10T23:00:00Z", now: now, timeZone: utc), "Due today")
        XCTAssertEqual(dueLabel("2026-03-11T01:00:00Z", now: now, timeZone: utc), "Due tomorrow")
        XCTAssertEqual(dueLabel("2026-03-13T01:00:00Z", now: now, timeZone: utc), "Due Friday")
        XCTAssertEqual(dueLabel("2026-04-20T01:00:00Z", now: now, timeZone: utc), "Due 20 Apr")
    }

    func testLocalNetworkHosts() {
        for host in ["localhost", "brain.local", "10.0.0.2", "192.168.1.20", "172.20.1.1", "127.0.0.1"] {
            XCTAssertTrue(isLocalNetworkHost(host), host)
        }
        for host in ["robbie.example.org", "172.32.0.1", "8.8.8.8", "192.168.1", "10.0.0.300"] {
            XCTAssertFalse(isLocalNetworkHost(host), host)
        }
    }

    func testUnpairWarnings() {
        XCTAssertEqual(unpairWarnings(Unsent(waiting: 0, refused: 0), recording: false), "")
        XCTAssertTrue(unpairWarnings(Unsent(waiting: 1, refused: 0), recording: false).contains("1 item has not"))
        let both = unpairWarnings(Unsent(waiting: 2, refused: 3), recording: true)
        XCTAssertTrue(both.contains("2 items have not"))
        XCTAssertTrue(both.contains("3 items were refused"))
        XCTAssertTrue(both.contains("A recording is in progress"))
    }

    func testChoiceAndCommandWords() {
        XCTAssertTrue(needsChoice(owner: "u1", spaceId: "", pending: true))
        XCTAssertFalse(needsChoice(owner: "u1", spaceId: "s", pending: true))
        XCTAssertFalse(needsChoice(owner: deviceOwner("d"), spaceId: "", pending: true))
        XCTAssertEqual(strayKind(nil), "A recording")
        XCTAssertEqual(describeCommand("claim.propose"), "A line you cited")
    }

    // MARK: Ogg Opus to CAF

    private func page(_ packets: [[UInt8]], granule: UInt64) -> [UInt8] {
        var lacing: [UInt8] = []
        for packet in packets {
            var left = packet.count
            while left >= 255 { lacing.append(255); left -= 255 }
            lacing.append(UInt8(left))
        }
        var out = Array("OggS".utf8) + [0, 0]
        for i in 0..<8 { out.append(UInt8(truncatingIfNeeded: granule >> (8 * UInt64(i)))) }
        out += [1, 2, 3, 4] + [0, 0, 0, 0] + [0, 0, 0, 0]
        out.append(UInt8(lacing.count))
        out += lacing
        for packet in packets { out += packet }
        return out
    }

    private func ogg(_ audio: [[UInt8]], granule: UInt64) -> Data {
        var head = Array("OpusHead".utf8) + [1, 1]
        head += [0x38, 0x01, 0x80, 0x3E, 0, 0, 0, 0, 0]
        return Data(page([head], granule: 0) + page([Array("OpusTags".utf8)], granule: 0) + page(audio, granule: granule))
    }

    private func number(_ data: Data, _ at: Int, _ count: Int) -> Int {
        data[at..<(at + count)].reduce(0) { $0 << 8 | Int($1) }
    }

    func testOggOpusIsRewrappedAsCaf() throws {
        // TOC 0x48: SILK wideband, 20 ms, one frame.
        let audio: [[UInt8]] = [[0x48] + Array(repeating: 7, count: 299), [0x48, 1, 2]]
        let caf = try XCTUnwrap(playableAudio(ogg(audio, granule: 1600)))
        XCTAssertEqual(caf.fileExtension, "caf")
        let data = caf.data
        XCTAssertEqual(Array(data.prefix(4)), Array("caff".utf8))
        XCTAssertEqual(Array(data[8..<12]), Array("desc".utf8))
        XCTAssertEqual(Array(data[28..<32]), Array("opus".utf8))
        XCTAssertEqual(number(data, 40, 4), 960)
        XCTAssertEqual(number(data, 44, 4), 1)
        XCTAssertEqual(Array(data[52..<56]), Array("pakt".utf8))
        XCTAssertEqual(number(data, 64, 8), 2)
        // 1600 samples in all, 312 of them priming.
        XCTAssertEqual(number(data, 72, 8), 1288)
        XCTAssertEqual(number(data, 80, 4), 312)
        XCTAssertEqual(Array(data[88..<91]), [0x82, 0x2C, 3])
        XCTAssertEqual(Array(data.suffix(3)), [0x48, 1, 2])
    }

    func testWhatCannotBePlayed() {
        XCTAssertNil(playableAudio(Data([0x1A, 0x45, 0xDF, 0xA3, 0, 0])))
        XCTAssertNil(cafFromOggOpus(Data("OggS".utf8)))
        XCTAssertEqual(playableAudio(Data([0, 0, 0, 24] + Array("ftypM4A ".utf8)))?.fileExtension, "m4a")
    }
}
