import XCTest
import PointCloud
@testable import OverheadKit
@testable import SkyGlance

final class AirframeTests: XCTestCase {
    /// The type table names models by string, across two libraries that do not
    /// import each other. A misspelt name would quietly draw a generic airliner.
    func testEveryNamedAirframeIsAModelInTheFleet() {
        for name in Sighting.airframes.keys {
            XCTAssertNotNil(FleetModel(rawValue: name), name)
            XCTAssertNotNil(Hangar.shape(name, count: 16), name)
        }
        XCTAssertNil(Hangar.shape("zeppelin", count: 16))
        XCTAssertNil(Hangar.shape(nil, count: 16))
    }

    func testNoTypeCodeIsClaimedByTwoAirframesOrByAHelicopterList() {
        var seen: [String: String] = [:]
        for (name, codes) in Sighting.airframes {
            for code in codes {
                XCTAssertNil(seen[code], "\(code) is in \(seen[code] ?? "") and \(name)")
                seen[code] = name
            }
        }
        // The Chinook and the Osprey are rotorcraft with models of their own.
        let both = Set(seen.keys).intersection(Sighting.rotorcraftTypes)
        XCTAssertEqual(both, ["H47", "V22"])
    }
}
