import XCTest
@testable import OverheadKit

private let observer = Coordinate(latitude: 51.47, longitude: -0.4543)
private let start = Date(timeIntervalSince1970: 1_800_000_000)

private func make(_ hex: String = "aaa111", km: Double = 5, type: String? = "A320",
                  registration: String? = "G-TEST", callsign: String? = "BAW1") -> Sighting {
    var fields: [String: Any] = ["hex": hex, "lat": observer.latitude + km / 111.195,
                                 "lon": observer.longitude, "alt_baro": 3000, "category": "A3"]
    fields["t"] = type
    fields["r"] = registration
    fields["flight"] = callsign
    let data = try! JSONSerialization.data(withJSONObject: fields)
    let aircraft = try! JSONDecoder().decode(Aircraft.self, from: data)
    return Sighting(aircraft: aircraft, observer: observer, sources: ["test"])!
}

final class LogbookTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private var file: URL { folder.appendingPathComponent("SkyGlance/logbook.sqlite") }

    /// Polls every three seconds from `offset`, once per distance given.
    private func fly(_ log: Logbook, _ hex: String = "aaa111", type: String? = "A320",
                     at offset: TimeInterval, km: [Double] = [5, 5]) throws {
        for (i, distance) in km.enumerated() {
            try log.record([make(hex, km: distance, type: type)],
                           at: start.addingTimeInterval(offset + Double(i) * 3))
        }
    }

    func testAPassKeepsItsClosestMoment() throws {
        let log = try Logbook(url: nil)
        try fly(log, at: 0, km: [8, 5, 3, 6])
        try log.closeAll()
        let passes = try log.passes()
        XCTAssertEqual(passes.count, 1)
        XCTAssertEqual(passes[0].closestKm, make(km: 3).slantRangeKm, accuracy: 0.01)
        XCTAssertEqual(passes[0].startedAt, start)
        XCTAssertEqual(passes[0].endedAt, start.addingTimeInterval(9))
        XCTAssertEqual(passes[0].registration, "G-TEST")
    }

    func testOneStrayPositionIsNotASighting() throws {
        let log = try Logbook(url: nil)
        try fly(log, at: 0, km: [5])
        try log.closeAll()
        XCTAssertEqual(try log.totals().passes, 0)
    }

    func testAShortAbsenceContinuesThePassAndALongOneStartsAnother() throws {
        let log = try Logbook(url: nil)
        try fly(log, at: 0)
        try fly(log, at: 10 * 60)
        XCTAssertEqual(try log.totals().passes, 1)
        try fly(log, at: 3 * 3600)
        XCTAssertEqual(try log.totals().passes, 2)
        XCTAssertEqual(try log.passes(ofAircraft: "aaa111").count, 2)
        XCTAssertEqual(try log.passes(ofAircraft: "aaa111").first, start)
    }

    func testAResumedPassKeepsAnEarlierCloserMoment() throws {
        let log = try Logbook(url: nil)
        try fly(log, at: 0, km: [3, 3])
        try fly(log, at: 5 * 60, km: [9, 9])
        try log.closeAll()
        XCTAssertEqual(try log.passes()[0].closestKm, make(km: 3).slantRangeKm, accuracy: 0.01)
    }

    func testSurvivesARestart() throws {
        do {
            let log = try Logbook(url: file)
            try fly(log, at: 0)
            try log.closeAll()
        }
        let reopened = try Logbook(url: file)
        XCTAssertEqual(try reopened.totals().aircraft, 1)
        XCTAssertFalse(reopened.isNewType(make()))
        // Quit and reopened while the same aircraft is still in view.
        try fly(reopened, at: 60)
        XCTAssertEqual(try reopened.totals().passes, 1)
    }

    func testFirstsAreMarkedOnceEach() throws {
        let log = try Logbook(url: nil)
        try fly(log, "aaa111", at: 0)
        try fly(log, "bbb222", at: 100)
        try fly(log, "aaa111", at: 4 * 3600)
        let oldestFirst = try log.passes().reversed().map { [$0.isFirstOfType, $0.isFirstOfAircraft] }
        XCTAssertEqual(Array(oldestFirst), [[true, true], [false, true], [false, false]])
    }

    /// The badge has to outlast the poll that writes the row, or nobody would see it.
    func testATypeStaysNewForTheWholeOfItsFirstPass() throws {
        let log = try Logbook(url: nil)
        XCTAssertTrue(log.isNewType(make()))
        try fly(log, at: 0, km: [5, 5, 5])
        XCTAssertTrue(log.isNewType(make("aaa111")))
        XCTAssertFalse(log.isNewType(make("bbb222")), "another of the same type is not new")
        try log.closeAll()
        XCTAssertFalse(log.isNewType(make("aaa111")))
        XCTAssertFalse(log.isNewType(make(type: nil)), "unknown is not new")
    }

    func testNothingIsCalledNewUntilThereIsSomethingToCompareWith() throws {
        let log = try Logbook(url: nil)
        XCTAssertFalse(log.isEstablished(at: start))
        try fly(log, at: 0)
        XCTAssertFalse(log.isEstablished(at: start.addingTimeInterval(86400)))
        XCTAssertTrue(log.isEstablished(at: start.addingTimeInterval(8 * 86400)))
    }

    func testTypesAreCountedByAircraftAndPass() throws {
        let log = try Logbook(url: nil)
        try fly(log, "aaa111", at: 0)
        try fly(log, "bbb222", at: 100)
        try fly(log, "aaa111", at: 4 * 3600)
        try fly(log, "ccc333", type: "B744", at: 5 * 3600)
        let types = try log.types()
        XCTAssertEqual(types.map(\.typeCode), ["B744", "A320"])
        XCTAssertEqual(types[1].aircraft, 2)
        XCTAssertEqual(types[1].passes, 3)
    }

    func testSearchMatchesTextLiterally() throws {
        let log = try Logbook(url: nil)
        try fly(log, at: 0)
        XCTAssertEqual(try log.passes(matching: "g-te").count, 1)
        XCTAssertEqual(try log.passes(matching: "baw").count, 1)
        XCTAssertEqual(try log.passes(matching: "%").count, 0)
        XCTAssertEqual(try log.passes(matching: "' OR 1=1 --").count, 0)
        XCTAssertEqual(try log.types(matching: "a32").count, 1)
    }

    func testClearing() throws {
        let log = try Logbook(url: nil)
        try fly(log, at: 0)
        try log.removeAll()
        XCTAssertEqual(try log.totals(), LogbookTotals())
        XCTAssertTrue(log.isNewType(make()))
    }

    func testCSV() throws {
        let log = try Logbook(url: nil)
        try fly(log, at: 0)
        let lines = try log.csv().components(separatedBy: "\r\n")
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines[1].contains("G-TEST,A320"), lines[1])
        XCTAssertEqual(lines[0].components(separatedBy: ",").count,
                       lines[1].components(separatedBy: ",").count)
    }

    func testCSVFieldsCannotBreakOutOrRun() {
        XCTAssertEqual(Logbook.csvField("a,\"b\""), "\"a,\"\"b\"\"\"")
        XCTAssertEqual(Logbook.csvField("=1+1"), "'=1+1")
        XCTAssertEqual(Logbook.csvField("plain"), "plain")
    }
}
