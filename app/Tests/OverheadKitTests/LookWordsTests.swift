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

    func testACommonTypeCodeHasAName() {
        XCTAssertEqual(LookWords.typeName(code: "A21N"), "A321neo")
        XCTAssertEqual(LookWords.typeName(code: "b38m"), "737 MAX 8")
        XCTAssertNil(LookWords.typeName(code: "ZZZZ"))
        // A name is never longer than a list row has room for.
        XCTAssertLessThanOrEqual(LookWords.commonTypes.values.map(\.count).max() ?? 0, 20)
    }

    func testTypeNamesLoseTheirMakers() {
        XCTAssertEqual(LookWords.typeName("BOMBARDIER BD-100 Challenger 350"), "BD-100 Challenger 350")
        XCTAssertEqual(LookWords.typeName("AIRBUS HELICOPTERS EC-135/635"), "EC-135")
        // A list of every variant is cut back to the family.
        XCTAssertEqual(LookWords.typeName("PA-28-201T/235/236"), "PA-28")
        XCTAssertEqual(LookWords.typeName("PIPER PA-28-140/150/160/180"), "PA-28")
        XCTAssertEqual(LookWords.typeName(code: "P28B"), "Piper Cherokee")
        XCTAssertEqual(LookWords.typeName("MCDONNELL DOUGLAS MD-11"), "MD-11")
        XCTAssertEqual(LookWords.typeName("BOEING 737 MAX 9"), "737 MAX 9")
        XCTAssertEqual(LookWords.typeName("AIRBUS A-320neo"), "A-320neo")
        XCTAssertEqual(LookWords.typeName("BELL 505 JetRanger X"), "505 JetRanger X")
        // The last word is never dropped, and a name is never cut to a scrap.
        XCTAssertEqual(LookWords.typeName("CESSNA CITATION"), "CITATION")
        XCTAssertEqual(LookWords.typeName("LEARJET 5"), "LEARJET 5")
        XCTAssertEqual(LookWords.typeName("Concorde"), "Concorde")
        XCTAssertEqual(LookWords.typeName(""), "")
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

    func testARouteWithinOneCityIsNotTheCityTwice() {
        let heliport = AirportRef(icao: "KJRB", iata: "JRB", name: "Downtown Manhattan Heliport", municipality: "New York")
        let kennedy = AirportRef(icao: "KJFK", iata: "JFK", name: "John F Kennedy International", municipality: "New York")
        XCTAssertEqual(LookWords.route(RouteInfo(airline: nil, origin: heliport, destination: heliport)),
                       "Round trip from New York")
        XCTAssertEqual(LookWords.route(RouteInfo(airline: nil, origin: heliport, destination: kennedy)),
                       "Downtown Manhattan Heliport to John F Kennedy International")
    }
}
