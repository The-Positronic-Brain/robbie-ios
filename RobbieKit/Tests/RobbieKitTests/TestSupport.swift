import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import RobbieKit

func temporaryDirectory(_ test: XCTestCase) -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("robbie-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    test.addTeardownBlock { try? FileManager.default.removeItem(at: url) }
    return url
}

func decode<T: Decodable>(_ type: T.Type, _ text: String) throws -> T {
    try JSONDecoder().decode(type, from: Data(text.utf8))
}

func json(_ text: String) -> JSONValue {
    try! JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
}

func failure(_ status: Int, _ title: String = "Request failed", _ detail: String? = nil) -> BrainError {
    BrainError(ProblemDetails(title: title, status: status, detail: detail))
}

/// A thread-safe box for what a `@Sendable` closure saw.
final class Box<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var held: Value
    init(_ value: Value) { held = value }
    var value: Value {
        get { lock.lock(); defer { lock.unlock() }; return held }
        set { lock.lock(); held = newValue; lock.unlock() }
    }
    func change(_ body: (inout Value) -> Void) {
        lock.lock()
        body(&held)
        lock.unlock()
    }
}

/// A Brain Server answered from a table: "METHOD /path" to status and body.
final class FakeBrain: @unchecked Sendable {
    struct Seen { let method: String; let path: String; let query: String; let headers: [String: String]; let body: Data }

    let seen = Box<[Seen]>([])
    let handler = Box<(Seen) throws -> (Int, String)>({ _ in (404, "{}") })

    var transport: HTTPTransport {
        { [seen, handler] request in
            let url = request.url!
            let entry = Seen(
                method: request.httpMethod ?? "GET", path: url.path, query: url.query ?? "",
                headers: request.allHTTPHeaderFields ?? [:], body: request.httpBody ?? Data()
            )
            seen.change { $0.append(entry) }
            let (status, body) = try handler.value(entry)
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (Data(body.utf8), response)
        }
    }

    func requests(_ path: String) -> [Seen] { seen.value.filter { $0.path == path } }
}
