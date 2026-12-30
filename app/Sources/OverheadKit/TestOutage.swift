import Foundation

/// Stands in for a dropped connection, so what the app does without the
/// internet can be watched without switching off anyone's Wi-Fi.
///
/// Off unless the app is started with `SKYGLANCE_TEST_OUTAGE` set to a span of
/// seconds since launch, such as `20-80`. During that span every request the
/// app makes fails the way it does offline.
final class OutageProtocol: URLProtocol {
    static let launched = Date()
    static let span: ClosedRange<TimeInterval>? = span(from: ProcessInfo.processInfo.environment["SKYGLANCE_TEST_OUTAGE"])

    static func span(from text: String?) -> ClosedRange<TimeInterval>? {
        guard let parts = text?.split(separator: "-"), parts.count == 2,
              let from = TimeInterval(parts[0]), let to = TimeInterval(parts[1]), from <= to else { return nil }
        return from...to
    }

    override class func canInit(with request: URLRequest) -> Bool {
        guard let span else { return false }
        return span.contains(Date().timeIntervalSince(launched))
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    override func stopLoading() {}
}

extension URLSessionConfiguration {
    /// Every session the app makes goes through this, so a test outage reaches all of them.
    func allowingTestOutage() -> URLSessionConfiguration {
        guard OutageProtocol.span != nil else { return self }
        _ = OutageProtocol.launched
        protocolClasses = [OutageProtocol.self] + (protocolClasses ?? [])
        return self
    }
}
