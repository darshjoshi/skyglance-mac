import Foundation

/// What adsb.lol will still answer today, as its own response headers report it.
///
/// Since late 2026 it allows 500 requests a day per IP address without a key, and about
/// ten a minute. Polling it every three seconds spends the day's allowance in under half
/// an hour. The server's count is trusted over our own because the MCP server, or anything
/// else in the same house, may be spending the same allowance.
struct Allowance: Sendable {
    private(set) var limit: Double = 500
    private(set) var remaining: Double = 500
    private(set) var resetsAt: Date = .distantPast
    private(set) var blockedUntil: Date = .distantPast

    private static let day: TimeInterval = 86_400
    /// How long to hold off after a 429 that does not say.
    private static let defaultPause: TimeInterval = 30

    func isBlocked(at now: Date) -> Bool { now < blockedUntil }

    mutating func observe(status: Int, header: (String) -> String?, now: Date) {
        func number(_ name: String) -> Double? { header(name).flatMap(Double.init) }
        if let limit = number("x-ratelimit-limit"), let left = number("x-ratelimit-remaining") {
            self.limit = limit
            remaining = left
            if let reset = number("x-ratelimit-reset") { resetsAt = now.addingTimeInterval(reset) }
        }
        guard status == 429 else { return }
        // A burst earns a 429 with most of the day left, so only a spent allowance is
        // worth waiting out until the reset.
        let untilReset = remaining == 0 ? resetsAt.timeIntervalSince(now) : Self.defaultPause
        let pause = number("retry-after") ?? max(untilReset, Self.defaultPause)
        blockedUntil = now.addingTimeInterval(min(max(pause, 1), Self.day))
    }

    /// Seconds between requests while standing in for a failed feed: brisk through the
    /// first half of the allowance, then spread so that the rest lasts until the reset.
    func standbySpacing(at now: Date) -> TimeInterval {
        let brisk: TimeInterval = 30
        guard now < resetsAt, remaining < limit / 2 else { return brisk }
        return max(brisk, resetsAt.timeIntervalSince(now) / max(1, remaining))
    }
}
