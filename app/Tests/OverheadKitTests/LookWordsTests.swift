import XCTest
@testable import OverheadKit

final class LookWordsTests: XCTestCase {
    func testCompassWordsCoverTheWholeCircle() {
        XCTAssertEqual(LookWords.compass(0), "north")
        XCTAssertEqual(LookWords.compass(22), "north")
        XCTAssertEqual(LookWords.compass(23), "northeast")
        XCTAssertEqual(LookWords.compass(135), "southeast")
        XCTAssertEqual(LookWords.compass(338), "north")
        XCTAssertEqual(LookWords.compass(359.9), "north")
        XCTAssertEqual(LookWords.compass(-90), "west")
        XCTAssertEqual(LookWords.compass(720 + 180), "south")
    }

    func testHeadlineAndPlace() {
        XCTAssertEqual(LookWords.headline(bearingDegrees: 135, elevationDegrees: 34.6), "Look southeast, 35° up")
        XCTAssertEqual(LookWords.place(bearingDegrees: 180, elevationDegrees: 42), "South, 42° up")
    }

    func testFistsOnlyWhereTheyHelp() {
        XCTAssertNil(LookWords.fists(elevationDegrees: 4))
        XCTAssertEqual(LookWords.fists(elevationDegrees: 10), "One fist up")
        XCTAssertEqual(LookWords.fists(elevationDegrees: 35), "Three and a half fists up")
        XCTAssertEqual(LookWords.fists(elevationDegrees: 40), "Four fists up")
        XCTAssertNil(LookWords.fists(elevationDegrees: 48))
        XCTAssertNil(LookWords.fists(elevationDegrees: 88))
    }

    func testRouteNeedsBothEnds() {
        let dubai = AirportRef(icao: "OMDB", iata: "DXB", name: "Dubai International", municipality: "Dubai")
        let newYork = AirportRef(icao: "KJFK", iata: "JFK", name: nil, municipality: "New York")
        XCTAssertEqual(LookWords.route(RouteInfo(airline: "Emirates", origin: dubai, destination: newYork)),
                       "Dubai to New York")
        XCTAssertNil(LookWords.route(RouteInfo(airline: "Emirates", origin: dubai, destination: nil)))
        XCTAssertNil(LookWords.route(nil))
        let bare = AirportRef(icao: "KTEB", iata: nil)
        XCTAssertEqual(LookWords.route(RouteInfo(airline: nil, origin: bare, destination: newYork)),
                       "KTEB to New York")
    }
}
