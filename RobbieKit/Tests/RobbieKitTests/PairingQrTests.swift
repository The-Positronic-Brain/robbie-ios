import XCTest
@testable import RobbieKit

private let code = "A1B2C-D3E4F-G5H6J-K7M8N"

private func payload(_ server: String = "https%3A%2F%2Frobbie.example.com", code: String = code, v: String = "1") -> String {
    "robbie://pair?v=\(v)&server=\(server)&code=\(code)"
}

final class PairingQrTests: XCTestCase {

    private func valid(_ text: String, file: StaticString = #filePath, line: UInt = #line) -> PairingQr? {
        if case .valid(let qr) = parsePairingQr(text) { return qr }
        XCTFail("not valid: \(text)", file: file, line: line)
        return nil
    }

    private func refused(_ texts: String..., file: StaticString = #filePath, line: UInt = #line) {
        for text in texts {
            XCTAssertEqual(parsePairingQr(text), .notRobbie, text, file: file, line: line)
        }
    }

    func testReadsWhatTheWebShows() {
        let qr = valid(payload())
        XCTAssertEqual(qr?.server, "https://robbie.example.com")
        XCTAssertEqual(qr?.host, "robbie.example.com")
        XCTAssertEqual(qr?.code, code)
        XCTAssertEqual(qr?.isHttps, true)
    }

    func testReadsAddressesWithPortsAndIpHosts() {
        XCTAssertEqual(valid(payload("http%3A%2F%2F192.168.1.20%3A8095"))?.server, "http://192.168.1.20:8095")
        XCTAssertEqual(valid(payload("http%3A%2F%2F192.168.1.20"))?.isHttps, false)
        XCTAssertEqual(valid(payload("http%3A%2F%2F%5B%3A%3A1%5D%3A8080"))?.host, "::1")
        XCTAssertEqual(valid(payload("HTTPS%3A%2F%2FRobbie.Example.com"))?.server, "https://robbie.example.com")
        XCTAssertNotNil(valid("robbie://pair?code=\(code)&server=https%3A%2F%2Fa.example&v=1"))
    }

    func testTheCodeNeverShowsInText() {
        for shown in [
            String(describing: valid(payload())!), String(reflecting: valid(payload())!),
            String(describing: parsePairingQr(payload())),
        ] {
            XCTAssertFalse(shown.contains("A1B2C"), shown)
        }
    }

    func testRefusesAnotherSchemeOrHost() {
        refused(
            payload().replacingOccurrences(of: "robbie://", with: "https://"),
            payload().replacingOccurrences(of: "robbie://", with: "ROBBIE://"),
            payload().replacingOccurrences(of: "robbie://", with: "robbie:"),
            payload().replacingOccurrences(of: "//pair?", with: "//enroll?"),
            payload().replacingOccurrences(of: "//pair?", with: "//pair/?"),
            payload().replacingOccurrences(of: "//pair?", with: "//user@pair?"),
            "https://robbie.example.com",
            ""
        )
    }

    func testRefusesDuplicatedMissingAndExtraParameters() {
        refused(
            payload() + "&server=https%3A%2F%2Fevil.example",
            payload() + "&code=\(code)",
            payload() + "&v=1",
            payload() + "&next=1",
            payload() + "&",
            payload() + "#x",
            "robbie://pair?v=1&server=https%3A%2F%2Fa.example",
            "robbie://pair?v=1&code=\(code)",
            "robbie://pair?server=https%3A%2F%2Fa.example&code=\(code)",
            payload().replacingOccurrences(of: "v=1", with: "%76=1"),
            payload() + "&%73erver=https%3A%2F%2Fevil.example"
        )
    }

    func testSaysWhenTheCodeIsFromANewerVersion() {
        XCTAssertEqual(parsePairingQr(payload(v: "2")), .newerVersion)
        XCTAssertEqual(parsePairingQr("robbie://pair?v=2&something=else"), .newerVersion)
        refused(payload(v: ""), payload(v: "one"), payload(v: "%31"))
    }

    func testRefusesUserInfoPathQueryAndFragment() {
        refused(
            payload("https%3A%2F%2Fuser%40evil.example"),
            payload("https%3A%2F%2Frobbie.example.com%3A443%40evil.example"),
            payload("https%3A%2F%2Fa.example%2F"),
            payload("https%3A%2F%2Fa.example%2Fv1"),
            payload("https%3A%2F%2Fa.example%3Fx%3D1"),
            payload("https%3A%2F%2Fa.example%23x"),
            payload("https%3A%2F%2Fa.example%5C%40evil.example"),
            payload("ftp%3A%2F%2Fa.example"),
            payload("javascript%3Aalert(1)"),
            payload("a.example"),
            payload("")
        )
    }

    func testRefusesHostsAndPortsThatAreNotWhatTheySeem() {
        refused(
            payload("https%3A%2F%2F2130706433"),
            payload("https%3A%2F%2F0x7f.0.0.1"),
            payload("https%3A%2F%2F127.1"),
            payload("https%3A%2F%2F0177.0.0.1"),
            payload("https%3A%2F%2Fa..example"),
            payload("https%3A%2F%2F-a.example"),
            payload("https%3A%2F%2Fa.example."),
            payload("https%3A%2F%2Fa.example%3A0"),
            payload("https%3A%2F%2Fa.example%3A70000"),
            payload("https%3A%2F%2Fa.example%3A")
        )
    }

    func testRefusesEncodedTricks() {
        refused(
            payload("https%3A%2F%2Fa.example%252F"),
            payload("https%3A%2F%2Fa.example%00"),
            payload("https%3A%2F%2Fa.example%0A"),
            payload("https%3A%2F%2Fa.example%20"),
            payload("https%3A%2F%2F%D0%B0.example"),
            payload("https%3A%2F%2F\u{0430}.example"),
            payload("https%3A%2F%2Fa.example%2"),
            payload("https%3A%2F%2Fa.example%zz"),
            payload() + "\n"
        )
    }

    func testRefusesACodeOfTheWrongShape() {
        refused(
            payload(code: ""),
            payload(code: "A1B2C"),
            payload(code: "A1B2C-D3E4F-G5H6J-K7M8NX"),
            payload(code: "I1B2C-D3E4F-G5H6J-K7M8N"),
            payload(code: "A1B2C+D3E4F+G5H6J+K7M8N"),
            payload(code: "A1B2C%2FD3E4F-G5H6J-K7M8N")
        )
    }

    func testRefusesOversizedInput() {
        refused(
            payload("https%3A%2F%2F" + String(repeating: "a", count: 2000)),
            payload() + "&x=" + String(repeating: "a", count: 5000),
            payload("https%3A%2F%2F" + Array(repeating: "abcd", count: 60).joined(separator: "."))
        )
    }

    func testPlainHttpIsRefusedOnlyWhereThePlatformForbidsIt() {
        let never: (String) -> Bool = { _ in false }
        XCTAssertNotNil(insecureServerProblem("http://192.168.1.20:8080", cleartextAllowed: never))
        XCTAssertNotNil(insecureServerProblem(" HTTP://a.example/ ", cleartextAllowed: never))
        XCTAssertNil(insecureServerProblem("https://a.example", cleartextAllowed: never))
        XCTAssertNil(insecureServerProblem("http://a.example") { _ in true })
        var asked: [String] = []
        _ = insecureServerProblem("http://user@a.example:80/x") { asked.append($0); return true }
        _ = insecureServerProblem("http://[::1]:8080") { asked.append($0); return true }
        XCTAssertEqual(asked, ["a.example", "::1"])
    }

    func testAnAddressTypedWithoutASchemeMeansHttps() {
        XCTAssertEqual(typedServerAddress(" robbie.example.org "), "https://robbie.example.org")
        XCTAssertEqual(typedServerAddress("localhost:8080"), "https://localhost:8080")
        XCTAssertEqual(typedServerAddress("http://10.0.2.2:8080"), "http://10.0.2.2:8080")
        XCTAssertEqual(typedServerAddress("HTTPS://a.example"), "HTTPS://a.example")
        XCTAssertEqual(typedServerAddress("  "), "")
    }
}
