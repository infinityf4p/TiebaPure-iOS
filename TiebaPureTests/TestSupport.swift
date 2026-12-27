import XCTest
import os

extension XCTestCase {
    func makeScratchDefaults(function: String = #function) throws -> UserDefaults {
        let suiteName = "\(function).\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        addTeardownBlock {
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }
        return defaults
    }

    func makeStubSession(handler: @escaping @Sendable (URLRequest) throws -> Data) -> URLSession {
        let id = UUID().uuidString
        SessionStubProtocol.handlers.withLock { $0[id] = handler }
        addTeardownBlock {
            SessionStubProtocol.handlers.withLock { $0[id] = nil }
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SessionStubProtocol.self]
        configuration.httpAdditionalHeaders = [SessionStubProtocol.idHeader: id]
        return URLSession(configuration: configuration)
    }
}

/// Keep independent responses for tests that construct more than one client.
/// Only the lookup takes the lock. Handlers can suspend a request or assert
/// synchronously without blocking unrelated sessions.
private final class SessionStubProtocol: URLProtocol {
    typealias Handler = @Sendable (URLRequest) throws -> Data
    static let idHeader = "X-TiebaPure-Stub-ID"
    static let handlers = OSAllocatedUnfairLock(initialState: [String: Handler]())

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            let id = try XCTUnwrap(request.value(forHTTPHeaderField: Self.idHeader))
            let handler = try XCTUnwrap(Self.handlers.withLock { $0[id] })
            let data = try handler(request)
            let response = try XCTUnwrap(HTTPURLResponse(
                url: try XCTUnwrap(request.url),
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            ))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
