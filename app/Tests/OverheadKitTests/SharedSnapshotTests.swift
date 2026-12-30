import XCTest
@testable import OverheadKit

final class SharedSnapshotTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("snapshot-\(UUID().uuidString)")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private let best = SharedSnapshot.Best(label: "UAE201", typeCode: "A388", typeName: "Airbus A380-800",
                                           lookDirection: "WSW", elevationDegrees: 59, obstruction: nil)

    func testWhatIsWrittenIsWhatIsRead() throws {
        let written = SharedSnapshot(capturedAt: Date(timeIntervalSince1970: 1_800_000_000),
                                     aircraftInRange: 12, best: best)
        try written.write(to: folder)
        XCTAssertEqual(SharedSnapshot.read(from: folder), written)
    }

    func testNoFileAndABrokenFileBothReadAsNothing() throws {
        XCTAssertNil(SharedSnapshot.read(from: folder))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: folder.appendingPathComponent(SharedSnapshot.fileName))
        XCTAssertNil(SharedSnapshot.read(from: folder))
    }

    /// A widget must not go on saying "look west" about an aircraft that left.
    func testASnapshotStopsBeingCurrent() {
        let captured = Date(timeIntervalSince1970: 1_800_000_000)
        let snapshot = SharedSnapshot(capturedAt: captured, aircraftInRange: 3, best: best)
        XCTAssertTrue(snapshot.isCurrent(at: captured.addingTimeInterval(60)))
        XCTAssertFalse(snapshot.isCurrent(at: captured.addingTimeInterval(SharedSnapshot.lifetime)))
    }

    func testOnlyAVisibleChangeCountsAsDifferent() {
        let first = SharedSnapshot(capturedAt: Date(timeIntervalSince1970: 0), aircraftInRange: 3, best: best)
        var later = first
        later.capturedAt = Date(timeIntervalSince1970: 5)
        XCTAssertTrue(later.showsTheSame(as: first))
        later.aircraftInRange = 4
        XCTAssertFalse(later.showsTheSame(as: first))
        XCTAssertFalse(first.showsTheSame(as: nil))
    }

    /// An unsigned build has no team, and the build setting then expands to an
    /// identifier that starts with a dot or is left unexpanded.
    func testABuildWithNoTeamHasNoGroup() {
        XCTAssertNil(SharedSnapshot.groupIdentifier(from: [:]))
        XCTAssertNil(SharedSnapshot.groupIdentifier(from: ["SkyGlanceAppGroup": ""]))
        XCTAssertNil(SharedSnapshot.groupIdentifier(from: ["SkyGlanceAppGroup": ".com.darshjoshi.skyglance"]))
        XCTAssertNil(SharedSnapshot.groupIdentifier(from: ["SkyGlanceAppGroup": "$(DEVELOPMENT_TEAM).com.darshjoshi.skyglance"]))
        XCTAssertEqual(SharedSnapshot.groupIdentifier(from: ["SkyGlanceAppGroup": "ABCDE12345.com.darshjoshi.skyglance"]),
                       "ABCDE12345.com.darshjoshi.skyglance")
    }
}
