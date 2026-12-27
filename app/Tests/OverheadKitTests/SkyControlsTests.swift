import XCTest
@testable import OverheadKit

final class SkyControlsTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("sky-controls-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testNothingIsPausedUntilSomethingSaysSo() {
        XCTAssertEqual(SkyControls.read(from: folder), SkyControls())
        XCTAssertEqual(SkyControls.read(from: nil), SkyControls())
        XCTAssertFalse(SkyControls().isQuiet)
        XCTAssertNil(SkyControls().reason)
    }

    func testAPauseIsKeptAndReadBack() throws {
        try SkyControls.update(in: folder) { $0.alertsPaused = true }
        let read = SkyControls.read(from: folder)
        XCTAssertTrue(read.alertsPaused)
        XCTAssertTrue(read.isQuiet)
        XCTAssertEqual(read.reason, "Alerts are paused.")
    }

    func testAFocusEndingLeavesTheUsersOwnPauseAlone() throws {
        try SkyControls.update(in: folder) { $0.alertsPaused = true }
        try SkyControls.update(in: folder) { $0.pausedByFocus = true }
        try SkyControls.update(in: folder) { $0.pausedByFocus = false }
        XCTAssertTrue(SkyControls.read(from: folder).isQuiet)

        try SkyControls.update(in: folder) { $0.alertsPaused = false }
        try SkyControls.update(in: folder) { $0.pausedByFocus = true }
        let read = SkyControls.read(from: folder)
        XCTAssertTrue(read.isQuiet)
        XCTAssertEqual(read.reason, "Alerts are paused by your Focus.")
    }

    func testAFileThatIsNotOursPausesNothing() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: folder.appendingPathComponent("sky-controls.json"))
        XCTAssertFalse(SkyControls.read(from: folder).isQuiet)
    }

    // MARK: - The sky in a sentence

    private func snapshot(best: SharedSnapshot.Best?, inRange: Int = 12, age: TimeInterval = 5) -> SharedSnapshot {
        SharedSnapshot(capturedAt: Date(timeIntervalSinceNow: -age), aircraftInRange: inRange, best: best)
    }

    func testTheBestAircraftIsSaidWithWhereToLook() {
        let best = SharedSnapshot.Best(label: "UAE201", typeCode: "A388", typeName: "AIRBUS A-380-800",
                                       lookDirection: "SE", elevationDegrees: 35, bearingDegrees: 135,
                                       obstruction: nil)
        XCTAssertEqual(snapshot(best: best).spokenSummary(), "Look southeast, 35° up: A-380-800, UAE201.")
    }

    func testATypeCodeAloneStillGetsAName() {
        let best = SharedSnapshot.Best(label: "BAW12", typeCode: "B38M", typeName: nil,
                                       lookDirection: "N", elevationDegrees: 20, obstruction: nil)
        XCTAssertEqual(snapshot(best: best).spokenSummary(), "Look N, 20° up: 737 MAX 8, BAW12.")
    }

    func testSomethingInTheWayIsSaid() {
        let best = SharedSnapshot.Best(label: "BAW12", typeCode: "A320", typeName: nil,
                                       lookDirection: "N", elevationDegrees: 20, obstruction: "too cloudy to see")
        XCTAssertEqual(snapshot(best: best).spokenSummary(),
                       "The closest is A320, but it is too cloudy to see. 12 aircraft are in range.")
    }

    func testAnEmptyOrStaleSkyIsSaidPlainly() {
        XCTAssertEqual(snapshot(best: nil, inRange: 0).spokenSummary(), "No aircraft are in range right now.")
        XCTAssertEqual(snapshot(best: nil, inRange: 1).spokenSummary(),
                       "Nothing is worth looking up for right now. 1 aircraft is in range.")
        XCTAssertEqual(snapshot(best: nil, age: 600).spokenSummary(), "SkyGlance has no fresh positions right now.")
    }

    func testASnapshotFromAnOlderBuildStillReads() throws {
        let old = #"{"capturedAt":"2026-12-27T10:00:00Z","aircraftInRange":3,"best":{"label":"X","lookDirection":"W","elevationDegrees":10}}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let read = try decoder.decode(SharedSnapshot.self, from: Data(old.utf8))
        XCTAssertNil(read.best?.bearingDegrees)
    }
}
