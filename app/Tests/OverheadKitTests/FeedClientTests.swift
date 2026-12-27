import XCTest
@testable import OverheadKit

private let heathrow = Coordinate(latitude: 51.47, longitude: -0.45)
private let newark = Coordinate(latitude: 40.69, longitude: -74.17)
private let lol = "api.adsb.lol"
private let fi = "opendata.adsb.fi"

private func sky(_ hexes: String..., lat: Double = 51.5, track: Double = 0,
                 speed: Double = 0) -> StubbedNetwork.Reply {
    let aircraft = hexes.map {
        #"{"hex":"\#($0)","lat":\#(lat),"lon":-0.45,"alt_baro":10000,"gs":\#(speed),"track":\#(track),"seen_pos":1}"#
    }
    return .init(body: #"{"ac":[\#(aircraft.joined(separator: ","))]}"#)
}

final class FeedClientTests: XCTestCase {
    private func client(_ network: StubbedNetwork) -> FeedClient {
        FeedClient(userAgent: network.userAgent, configuration: network.configuration,
                   now: { network.now })
    }

    private func poll(_ client: FeedClient, at place: Coordinate = heathrow) async -> Snapshot {
        await client.snapshot(around: place, background: true)
    }

    // MARK: Which feed is asked

    /// Three-second polling spent adsb.lol's 500 requests in 25 minutes.
    func testPollingLeavesAdsbLolAlone() async {
        let network = StubbedNetwork { _ in sky("a1") }
        let feeds = client(network)
        for _ in 0..<50 {
            let snapshot = await poll(feeds)
            XCTAssertEqual(snapshot.contributingSources, ["adsb.fi"])
            XCTAssertFalse(snapshot.isDegraded)
            network.advance(3)
        }
        XCTAssertEqual(network.count(lol), 0)
        XCTAssertEqual(network.count(fi), 50)
    }

    /// Someone in setup is waiting to hear whether anything covers their house.
    func testAnInteractiveQuestionAsksBothAndMerges() async {
        let network = StubbedNetwork { $0.host == lol ? sky("a1", "a2") : sky("a2", "a3") }
        let snapshot = await client(network).snapshot(around: heathrow)
        XCTAssertEqual(Set(snapshot.sightings.map(\.id)), ["a1", "a2", "a3"])
        XCTAssertEqual(snapshot.contributingSources, ["adsb.fi", "adsb.lol"])
        XCTAssertFalse(FeedSource.all.contains { $0.name == "airplanes.live" })
    }

    func testAdsbLolStandsInWhenAdsbFiFailsWithoutBeingPolled() async {
        let network = StubbedNetwork { $0.host == lol ? sky("a1") : nil }
        let feeds = client(network)
        for _ in 0..<40 {   // two minutes
            let snapshot = await poll(feeds)
            XCTAssertEqual(snapshot.sightings.map(\.id), ["a1"])
            XCTAssertFalse(snapshot.isStale)
            XCTAssertTrue(snapshot.isDegraded)
            network.advance(3)
        }
        XCTAssertLessThanOrEqual(network.count(lol), 5)
    }

    /// Setup would say "1 aircraft there" and the panel then stay empty for ever.
    func testAdsbLolStandsInWhereAdsbFiHearsNothing() async {
        let network = StubbedNetwork { $0.host == lol ? sky("a1") : sky() }
        let snapshot = await poll(client(network))
        XCTAssertEqual(snapshot.sightings.map(\.id), ["a1"])
    }

    func testAnEmptySkyIsNotAskedAboutAllNight() async {
        let network = StubbedNetwork { _ in sky() }
        let feeds = client(network)
        for _ in 0..<1200 {   // an hour
            let snapshot = await poll(feeds)
            XCTAssertNil(snapshot.error)
            XCTAssertFalse(snapshot.isStale)
            network.advance(3)
        }
        XCTAssertLessThanOrEqual(network.count(lol), 13)
    }

    /// 360 kt north for 27 s is 5 km, which is 0.045° of latitude.
    func testStandbyPositionsMoveBetweenAnswers() async throws {
        let network = StubbedNetwork { $0.host == lol ? sky("a1", lat: 51.5, speed: 360) : nil }
        let feeds = client(network)
        _ = await poll(feeds)
        network.advance(27)
        let snapshot = await poll(feeds)
        let latitude = try XCTUnwrap(snapshot.sightings.first).coordinate.latitude
        XCTAssertEqual(latitude, 51.545, accuracy: 0.001)
        XCTAssertEqual(network.count(lol), 1)
    }

    // MARK: Limits

    func testA429IsHonouredAndIsNotCountedAsAFault() async {
        let network = StubbedNetwork {
            $0.host == lol ? .init(status: 429, headers: ["Retry-After": "40"], body: "slow down") : nil
        }
        let feeds = client(network)
        for _ in 0..<13 { _ = await poll(feeds); network.advance(3) }   // 39 s
        XCTAssertEqual(network.count(lol), 1)
        let health = await feeds.healthReport()["adsb.lol"]
        XCTAssertEqual(health?.consecutiveFailures, 0)
        network.advance(3)
        _ = await poll(feeds)
        XCTAssertEqual(network.count(lol), 2)
    }

    func testTheAllowanceLastsUntilItResets() {
        var allowance = Allowance()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func report(_ remaining: Int, status: Int = 200, retryAfter: String? = nil) {
            let headers = ["x-ratelimit-limit": "500", "x-ratelimit-remaining": "\(remaining)",
                           "x-ratelimit-reset": "36000", "retry-after": retryAfter]
            allowance.observe(status: status, header: { headers[$0] ?? nil }, now: now)
        }
        XCTAssertEqual(allowance.standbySpacing(at: now), 30)
        report(400)
        XCTAssertEqual(allowance.standbySpacing(at: now), 30)
        report(100)
        XCTAssertEqual(allowance.standbySpacing(at: now), 360)

        // A burst: plenty left today, so hold off briefly.
        report(400, status: 429)
        XCTAssertTrue(allowance.isBlocked(at: now + 29))
        XCTAssertFalse(allowance.isBlocked(at: now + 31))
        // Spent: nothing until the reset.
        report(0, status: 429)
        XCTAssertTrue(allowance.isBlocked(at: now + 35_000))
        XCTAssertFalse(allowance.isBlocked(at: now + 36_001))
    }

    func testABrokenFeedIsLeftAloneForAWhile() async {
        let network = StubbedNetwork { $0.host == lol ? sky("a1") : .init(status: 500) }
        let feeds = client(network)
        for _ in 0..<10 { _ = await poll(feeds); network.advance(3) }
        XCTAssertEqual(network.count(fi), 3)
        network.advance(30)
        network.answer { _ in sky("a2") }
        let snapshot = await poll(feeds)
        XCTAssertEqual(snapshot.sightings.map(\.id), ["a2"])
    }

    // MARK: Falling back

    func testAnOutageShowsTheLastSkyBrieflyAndMarksItOld() async {
        let network = StubbedNetwork { _ in sky("a1") }
        let feeds = client(network)
        _ = await poll(feeds)
        network.answer { _ in nil }
        network.advance(60)
        let recent = await poll(feeds)
        XCTAssertTrue(recent.isStale)
        XCTAssertEqual(recent.sightings.map(\.id), ["a1"])
        network.advance(5 * 60)
        let later = await poll(feeds)
        XCTAssertEqual(later.error, "all sources unavailable")
        XCTAssertTrue(later.sightings.isEmpty)
    }

    func testAnOutageNeverShowsAnotherPlacesSky() async {
        let network = StubbedNetwork { _ in sky("a1") }
        let feeds = client(network)
        _ = await poll(feeds, at: heathrow)
        network.answer { _ in nil }
        network.advance(3)
        let snapshot = await poll(feeds, at: newark)
        XCTAssertNotNil(snapshot.error)
        XCTAssertTrue(snapshot.sightings.isEmpty)
    }

    /// The same for adsb.lol's carried answer, which is newer and so easier to misuse.
    func testStandbyIsNotCarriedToANewPlace() async {
        let network = StubbedNetwork { $0.host == lol ? sky("a1") : nil }
        let feeds = client(network)
        _ = await poll(feeds, at: heathrow)
        network.advance(3)
        network.answer { _ in nil }
        let snapshot = await poll(feeds, at: newark)
        XCTAssertTrue(snapshot.sightings.isEmpty)
    }

    func testChangingLocationMidRequestIsNotAFault() async {
        let network = StubbedNetwork { _ in Thread.sleep(forTimeInterval: 0.3); return sky("a1") }
        let feeds = client(network)
        let task = Task { await self.poll(feeds) }
        try? await Task.sleep(nanoseconds: 100_000_000)
        task.cancel()
        _ = await task.value
        let failures = await feeds.healthReport().values.map(\.failures)
        XCTAssertEqual(failures, [0, 0])
    }
}
