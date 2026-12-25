import Foundation

/// Answers a client's requests from the test instead of the network, and keeps the clock.
///
/// Clients under test take `userAgent` from here. It names the stub a request belongs to,
/// so tests running side by side never answer each other.
final class StubbedNetwork: @unchecked Sendable {
    struct Reply {
        var status = 200
        var headers: [String: String] = [:]
        var body = ""
    }

    /// Return nil for a connection that fails outright.
    typealias Handler = (URL) -> Reply?

    private let lock = NSLock()
    let userAgent = "SkyGlance tests \(UUID().uuidString)"
    private var handler: Handler
    private var requested: [URL] = []
    private var time = Date(timeIntervalSince1970: 1_800_000_000)

    private static let registryLock = NSLock()
    private static var registry: [String: StubbedNetwork] = [:]

    init(_ handler: @escaping Handler) {
        self.handler = handler
        Self.registryLock.lock(); defer { Self.registryLock.unlock() }
        Self.registry[userAgent] = self
    }

    func answer(_ handler: @escaping Handler) {
        lock.lock(); defer { lock.unlock() }
        self.handler = handler
    }

    var configuration: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return configuration
    }

    /// Hosts asked so far, in order.
    var hosts: [String] {
        lock.lock(); defer { lock.unlock() }
        return requested.compactMap(\.host)
    }

    func count(_ host: String) -> Int { hosts.filter { $0 == host }.count }

    var now: Date {
        lock.lock(); defer { lock.unlock() }
        return time
    }

    func advance(_ seconds: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        time += seconds
    }

    private func reply(to url: URL) -> Reply? {
        lock.lock()
        requested.append(url)
        let handler = self.handler
        lock.unlock()
        return handler(url)
    }

    private final class StubProtocol: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}

        override func startLoading() {
            let id = request.value(forHTTPHeaderField: "User-Agent") ?? ""
            StubbedNetwork.registryLock.lock()
            let network = StubbedNetwork.registry[id]
            StubbedNetwork.registryLock.unlock()
            guard let url = request.url, let reply = network?.reply(to: url),
                  let response = HTTPURLResponse(url: url, statusCode: reply.status,
                                                 httpVersion: "HTTP/1.1",
                                                 headerFields: reply.headers) else {
                client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}
