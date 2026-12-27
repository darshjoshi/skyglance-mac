import XCTest
@testable import OverheadKit

/// The one thing every user has to type. If this is wrong, nobody gets past the
/// first screen.
final class LocationInputTests: XCTestCase {

    private func coordinate(_ text: String) -> Coordinate? {
        if case .success(let c) = LocationInput.parse(text) { return c }
        return nil
    }

    private func problem(_ text: String) -> LocationInput.Problem? {
        if case .failure(let p) = LocationInput.parse(text) { return p }
        return nil
    }

    func testPlainDecimalPair() {
        let c = coordinate("51.47, -0.4543")
        XCTAssertEqual(c?.latitude, 51.47)
        XCTAssertEqual(c?.longitude, -0.4543)
    }

    /// The shapes people actually paste, rather than the one shape we asked for.
    func testToleratesRealWorldPastes() {
        let expected = Coordinate(latitude: 51.47, longitude: -0.4543)
        for text in ["51.47,-0.4543",
                     "  51.47 ,  -0.4543  ",
                     "51.47 -0.4543",
                     "51.47°, -0.4543°",
                     "51.47°  -0.4543°"] {
            XCTAssertEqual(coordinate(text), expected, "failed on \(text.debugDescription)")
        }
    }

    func testCompassLettersSetTheSign() {
        let newYork = Coordinate(latitude: 40.72, longitude: -74.03)
        for text in ["40.72 N, 74.03 W", "40.72° N, 74.03° W", "40.72N 74.03W",
                     "40.72n,74.03w", "40.72, 74.03 W"] {
            XCTAssertEqual(coordinate(text), newYork, "failed on \(text.debugDescription)")
        }
        XCTAssertEqual(coordinate("33.87 S, 151.21 E"),
                       Coordinate(latitude: -33.87, longitude: 151.21))
    }

    func testRejectsLettersThatMakeNoSense() {
        for text in ["40.72 N, -74.03 W", "74.03 W, 40.72 N", "N, W", "40.72 N"] {
            XCTAssertEqual(problem(text), .notTwoNumbers, "accepted \(text.debugDescription)")
        }
    }

    private func intended(_ latitude: Double, _ longitude: Double, _ zone: String,
                          at time: TimeInterval = 1_798_348_558) -> Coordinate? {
        LocationInput.likelyIntended(Coordinate(latitude: latitude, longitude: longitude),
                                     in: TimeZone(identifier: zone)!,
                                     at: Date(timeIntervalSince1970: time))
    }

    /// The one that happened: New York saved as Kyrgyzstan, and an empty sky.
    func testNoticesAMissingMinusSign() {
        let newYork = Coordinate(latitude: 40.72, longitude: -74.03)
        XCTAssertEqual(intended(40.72, 74.03, "America/New_York"), newYork)
        // Midsummer, when the clock is an hour off standard time.
        XCTAssertEqual(intended(40.72, 74.03, "America/New_York", at: 1_782_000_000), newYork)
        XCTAssertEqual(intended(19.08, -72.88, "Asia/Kolkata")?.longitude, 72.88)
        XCTAssertEqual(intended(34.05, 118.24, "America/Los_Angeles")?.longitude, -118.24)
    }

    func testLeavesCorrectAndUnclearLocationsAlone() {
        XCTAssertNil(intended(40.72, -74.03, "America/New_York"))
        XCTAssertNil(intended(51.47, 0.4543, "Europe/London"))
        XCTAssertNil(intended(43.8, 87.6, "Asia/Shanghai"))      // one zone for all of China
        XCTAssertNil(intended(-17.7, 178.0, "Pacific/Fiji"))     // beside the date line
        XCTAssertNil(intended(-13.8, -171.8, "Pacific/Apia"))    // UTC+13, west longitude
        XCTAssertNil(intended(51.47, -0.4543, "America/New_York"))  // someone travelling
        XCTAssertNil(intended(35.55, 139.78, "America/New_York"))
    }

    func testOurOwnPlaceholderParses() {
        XCTAssertNotNil(coordinate(LocationInput.example),
                        "the example we show must itself be valid input")
    }

    func testRoundTripsThroughFormat() {
        let original = Coordinate(latitude: -33.86882, longitude: 151.20929)
        let reparsed = coordinate(LocationInput.format(original))
        XCTAssertEqual(reparsed?.latitude ?? 0, original.latitude, accuracy: 0.00001)
        XCTAssertEqual(reparsed?.longitude ?? 0, original.longitude, accuracy: 0.00001)
    }

    func testRejectsWithASpecificReason() {
        XCTAssertEqual(problem(""), .empty)
        XCTAssertEqual(problem("   "), .empty)
        XCTAssertEqual(problem("London"), .notTwoNumbers)
        XCTAssertEqual(problem("51.47"), .notTwoNumbers)
        XCTAssertEqual(problem("51.47, -0.45, 12"), .notTwoNumbers)
        XCTAssertEqual(problem("91, 0"), .latitudeOutOfRange)
        XCTAssertEqual(problem("0, 181"), .longitudeOutOfRange)
    }

    /// Every rejection has to say something a person can act on.
    func testEveryProblemHasAUsefulMessage() {
        for p: LocationInput.Problem in [.empty, .notTwoNumbers,
                                        .latitudeOutOfRange, .longitudeOutOfRange] {
            XCTAssertFalse(p.message.isEmpty)
            XCTAssertTrue(p.message.count > 15, "\(p) message is too terse to help")
        }
    }

    /// 0,0 is a real place in the Gulf of Guinea. It must parse, because the app
    /// distinguishes "never configured" by the absence of the key, not by 0,0.
    func testNullIslandIsAValidLocation() {
        XCTAssertEqual(coordinate("0, 0"), Coordinate(latitude: 0, longitude: 0))
    }

    func testAcceptsTheExtremes() {
        XCTAssertEqual(coordinate("90, 180"), Coordinate(latitude: 90, longitude: 180))
        XCTAssertEqual(coordinate("-90, -180"), Coordinate(latitude: -90, longitude: -180))
    }
}
