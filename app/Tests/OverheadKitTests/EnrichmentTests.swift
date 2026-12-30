import XCTest
@testable import OverheadKit

/// Fixtures captured from the live services. These shapes are the fragile part —
/// they are third-party, undocumented, and change without notice.
final class EnrichmentWireFormatTests: XCTestCase {

    func testADSBDBRouteDecodes() throws {
        let json = """
        {"response":{"flightroute":{"callsign":"UAL36","callsign_icao":"UAL36",
        "airline":{"name":"United Airlines","icao":"UAL","iata":"UA"},
        "origin":{"country_iso_name":"US","elevation":18,"iata_code":"EWR","icao_code":"KEWR",
        "latitude":40.6925,"longitude":-74.168701,"municipality":"Newark",
        "name":"Newark Liberty International Airport"},
        "destination":{"country_iso_name":"GB","elevation":135,"iata_code":"EDI","icao_code":"EGPH",
        "latitude":55.95,"longitude":-3.3725,"municipality":"Edinburgh","name":"Edinburgh Airport"}}}}
        """
        let decoded = try JSONDecoder().decode(ADSBDBRouteResponse.self, from: Data(json.utf8))
        let route = try XCTUnwrap(decoded.response.flightroute)
        XCTAssertEqual(route.airline?.name, "United Airlines")
        XCTAssertEqual(route.origin?.iata_code, "EWR")
        XCTAssertEqual(route.destination?.municipality, "Edinburgh")
    }

    /// adsbdb answers an unknown callsign with a *string* where the object goes.
    /// Decoding must fail softly rather than throw into the caller.
    func testADSBDBUnknownCallsignDoesNotCrash() {
        let json = #"{"response":"unknown callsign"}"#
        XCTAssertThrowsError(
            try JSONDecoder().decode(ADSBDBRouteResponse.self, from: Data(json.utf8)),
            "the shape genuinely differs; the client must treat this as a miss")
    }

    func testADSBDBAircraftDecodes() throws {
        let json = """
        {"response":{"aircraft":{"type":"737NG 823/W","icao_type":"B738","manufacturer":"Boeing",
        "mode_s":"ADD793","registration":"N991NN","registered_owner":"American Airlines",
        "registered_owner_country_name":"United States"}}}
        """
        let decoded = try JSONDecoder().decode(ADSBDBAircraftResponse.self, from: Data(json.utf8))
        let aircraft = try XCTUnwrap(decoded.response.aircraft)
        XCTAssertEqual(aircraft.registration, "N991NN")
        XCTAssertEqual(aircraft.registered_owner, "American Airlines")
        XCTAssertEqual(aircraft.type, "737NG 823/W")
    }

    /// hexdb capitalises its keys, and a Swift member cannot be named `Type`.
    func testHexDBAircraftMapsCapitalisedKeys() throws {
        let json = """
        {"ModeS":"A8FFC4","Registration":"N67919","Manufacturer":"Bell",
        "ICAOTypeCode":"B06","Type":"206B Jet Ranger","RegisteredOwners":"Private"}
        """
        let decoded = try JSONDecoder().decode(HexDBAircraft.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.registration, "N67919")
        XCTAssertEqual(decoded.typeName, "206B Jet Ranger")
        XCTAssertEqual(decoded.manufacturer, "Bell")
        XCTAssertEqual(decoded.owners, "Private")
    }

    func testHexDBRouteDecodes() throws {
        let json = #"{"flight":"BAW117","route":"EGLL-KJFK","updatetime":1333306563}"#
        let decoded = try JSONDecoder().decode(HexDBRoute.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.route, "EGLL-KJFK")
        let parts = try XCTUnwrap(decoded.route).split(separator: "-")
        XCTAssertEqual(parts.count, 2)
    }

    func testPlanespottersDecodes() throws {
        let json = """
        {"photos":[{"id":"1919621",
        "thumbnail":{"src":"https://t.plnspttrs.net/a_t.jpg","size":{"width":200,"height":133}},
        "thumbnail_large":{"src":"https://t.plnspttrs.net/a_280.jpg","size":{"width":419,"height":280}},
        "link":"https://www.planespotters.net/photo/1919621","photographer":"Yihao Qin"}]}
        """
        let decoded = try JSONDecoder().decode(PlanespottersResponse.self, from: Data(json.utf8))
        let photo = try XCTUnwrap(decoded.photos?.first)
        XCTAssertEqual(photo.photographer, "Yihao Qin")
        XCTAssertEqual(photo.thumbnail_large?.src, "https://t.plnspttrs.net/a_280.jpg")
    }

    func testPlanespottersEmptyResultIsNotAnError() throws {
        let decoded = try JSONDecoder().decode(PlanespottersResponse.self,
                                               from: Data(#"{"photos":[]}"#.utf8))
        XCTAssertNil(decoded.photos?.first)
    }
}

final class EnrichmentModelTests: XCTestCase {

    /// A 356pt panel cannot fit "Newark Liberty International Airport".
    func testAirportPrefersMunicipality() {
        let full = AirportRef(icao: "KEWR", iata: "EWR", name: "Newark Liberty International Airport",
                              municipality: "Newark")
        XCTAssertEqual(full.shortName, "Newark")
        XCTAssertEqual(full.code, "EWR")

        // hexdb only ever supplies an ICAO code.
        let sparse = AirportRef(icao: "EGLL", iata: nil)
        XCTAssertEqual(sparse.shortName, "EGLL")
        XCTAssertEqual(sparse.code, "EGLL")
    }

    /// Roughly 1 in 7 aircraft has no route; a half-route must never render as "? → ?".
    func testHalfRouteIsNotComplete() {
        let half = RouteInfo(airline: "United", origin: AirportRef(icao: "KEWR", iata: "EWR"),
                             destination: nil)
        XCTAssertFalse(half.isComplete)

        let whole = RouteInfo(airline: "United",
                              origin: AirportRef(icao: "KEWR", iata: "EWR"),
                              destination: AirportRef(icao: "EGPH", iata: "EDI"))
        XCTAssertTrue(whole.isComplete)
    }

    func testEmptyDetailIsDetectable() {
        XCTAssertTrue(AircraftDetail(hex: "abc123").isEmpty)
        XCTAssertFalse(AircraftDetail(hex: "abc123",
                                      photo: PhotoInfo(thumbnailURL: "u", link: "l",
                                                       photographer: "p")).isEmpty)
    }
}

/// What is remembered, and what is asked for again.
final class EnrichmentCacheTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("skyglance-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func client(_ network: StubbedNetwork) -> EnrichmentClient {
        EnrichmentClient(userAgent: network.userAgent, cacheDirectory: directory,
                         configuration: network.configuration,
                         now: { network.now })
    }

    private static let unknown = StubbedNetwork.Reply(status: 404, body: #"{"response":"unknown"}"#)
    private static let known = StubbedNetwork.Reply(
        body: #"{"response":{"aircraft":{"type":"747-400","registration":"G-CIVA"}}}"#)

    /// These are volunteer-run services: an unknown aircraft must not be re-requested on
    /// every tap, nor after a restart.
    func testAGenuineMissSurvivesARestart() async {
        let network = StubbedNetwork { $0.host == "api.planespotters.net"
            ? .init(body: #"{"photos":[]}"#) : Self.unknown }
        _ = await client(network).detail(hex: "abc123", callsign: "BAW1", registration: "G-CIVA")
        let asked = network.hosts.count
        XCTAssertEqual(asked, 5)   // two databases for each of two questions, and a photo
        _ = await client(network).detail(hex: "abc123", callsign: "BAW1", registration: "G-CIVA")
        XCTAssertEqual(network.hosts.count, asked)
    }

    func testAMissExpires() async {
        let network = StubbedNetwork { _ in Self.unknown }
        let enrichment = client(network)
        let before = await enrichment.aircraft(hex: "abc123")
        XCTAssertNil(before)
        network.answer { _ in Self.known }
        network.advance(6 * 86_400)
        let early = await enrichment.aircraft(hex: "abc123")
        XCTAssertNil(early)
        network.advance(2 * 86_400)
        let after = await enrichment.aircraft(hex: "abc123")
        XCTAssertEqual(after?.registration, "G-CIVA")
    }

    /// One dropped connection used to make an aircraft unknown for good.
    func testAnOutageIsNotRemembered() async {
        let failures: [StubbedNetwork.Handler] = [
            { _ in nil }, { _ in .init(status: 503) }, { _ in .init(status: 429) },
            { _ in .init(body: "<html>busy</html>") },
            // One database not knowing is no answer when the other could not be asked.
            { $0.host == "hexdb.io" ? .init(status: 500) : Self.unknown },
        ]
        for (index, failure) in failures.enumerated() {
            let network = StubbedNetwork(failure)
            let enrichment = client(network)
            let hex = "abc12\(index)"
            let during = await enrichment.aircraft(hex: hex)
            XCTAssertNil(during)
            network.answer { _ in Self.known }
            network.advance(5)
            let after = await enrichment.aircraft(hex: hex)
            XCTAssertEqual(after?.registration, "G-CIVA", "failure \(index) was remembered")
        }
    }

    /// Files written by earlier versions hold a null for every outage.
    func testNullsFromOlderVersionsAreAskedForAgain() async throws {
        let old = #"{"aircraft":{"abc123":null,"def456":{"registration":"N1"}},"routes":{"BAW1":null},"photos":{}}"#
        try Data(old.utf8).write(to: directory.appendingPathComponent("enrichment.json"))
        let network = StubbedNetwork { _ in Self.known }
        let enrichment = client(network)
        let kept = await enrichment.aircraft(hex: "def456")
        XCTAssertEqual(kept?.registration, "N1")
        XCTAssertTrue(network.hosts.isEmpty)
        let again = await enrichment.aircraft(hex: "abc123")
        XCTAssertEqual(again?.registration, "G-CIVA")
    }
}

final class RoutePlausibilityTests: XCTestCase {
    private let boston = AirportRef(icao: "KBOS", iata: "BOS", name: "Logan", municipality: "Boston",
                                    latitude: 42.3643, longitude: -71.0052)
    private let provincetown = AirportRef(icao: "KPVC", iata: "PVC", name: "Provincetown Municipal",
                                          municipality: "Provincetown", latitude: 42.0719, longitude: -70.2214)
    private let heathrow = AirportRef(icao: "EGLL", iata: "LHR", name: "Heathrow", municipality: "London",
                                      latitude: 51.4706, longitude: -0.4619)
    private let kennedy = AirportRef(icao: "KJFK", iata: "JFK", name: "John F Kennedy", municipality: "New York",
                                     latitude: 40.6398, longitude: -73.7789)

    func testARouteOnTheFarSideOfTheContinentIsNotThisAircrafts() {
        // Seen live: a charter callsign over Los Angeles, looked up as Boston to Provincetown.
        let route = RouteInfo(airline: "NetJets", origin: boston, destination: provincetown)
        let losAngeles = Coordinate(latitude: 33.94, longitude: -118.40)
        XCTAssertFalse(route.isPlausible(near: losAngeles))
        let kept = route.checked(near: losAngeles)
        XCTAssertEqual(kept.airline, "NetJets")
        XCTAssertNil(kept.origin)
        XCTAssertNil(kept.destination)
    }

    func testARouteIsKeptAtItsEndsAndAlongItsWay() {
        let route = RouteInfo(airline: nil, origin: heathrow, destination: kennedy)
        XCTAssertTrue(route.isPlausible(near: Coordinate(latitude: 51.5, longitude: -0.13)))
        XCTAssertTrue(route.isPlausible(near: Coordinate(latitude: 40.77, longitude: -74.02)))
        // Mid-Atlantic, well north of the straight line, as the tracks run.
        XCTAssertTrue(route.isPlausible(near: Coordinate(latitude: 56, longitude: -35)))
        XCTAssertFalse(route.isPlausible(near: Coordinate(latitude: 25.25, longitude: 55.36)))
    }

    func testAShortHopAllowsForHoldingAndDiversions() {
        let route = RouteInfo(airline: nil, origin: boston, destination: provincetown)
        XCTAssertTrue(route.isPlausible(near: Coordinate(latitude: 41.7, longitude: -70.3)))
        // New York is 300 km off a 70 km route: near enough for a diversion.
        XCTAssertTrue(route.isPlausible(near: Coordinate(latitude: 41.5, longitude: -72.5)))
    }

    func testAnAircraftLandingSomewhereElseIsNotOnThisRoute() {
        // Seen live 2026-12-30: JBU1272 rolling out at LaGuardia, looked up as Richmond to Boston.
        let richmond = AirportRef(icao: "KRIC", iata: "RIC", name: "Richmond", municipality: "Richmond",
                                  latitude: 37.5052, longitude: -77.3197)
        let route = RouteInfo(airline: "JetBlue Airways", origin: richmond, destination: boston)
        let laGuardia = Coordinate(latitude: 40.7774, longitude: -73.8683)
        XCTAssertTrue(route.isPlausible(near: laGuardia))
        let onFinal = SeenAircraft(coordinate: laGuardia, altitudeFeet: 300, groundSpeedKnots: 133)
        XCTAssertFalse(route.isPlausible(for: onFinal))
        XCTAssertEqual(route.checked(for: onFinal).airline, "JetBlue Airways")
        XCTAssertNil(route.checked(for: onFinal).destination)
        // The same place at cruise is simply on the way.
        XCTAssertTrue(route.isPlausible(for: SeenAircraft(coordinate: laGuardia, altitudeFeet: 33000, groundSpeedKnots: 450)))
        // Low and fast is a jet passing, not one landing; no altitude says nothing.
        XCTAssertTrue(route.isPlausible(for: SeenAircraft(coordinate: laGuardia, altitudeFeet: 2500, groundSpeedKnots: 300)))
        XCTAssertTrue(route.isPlausible(for: SeenAircraft(coordinate: laGuardia, altitudeFeet: nil, groundSpeedKnots: 100)))
        // On approach to its own destination, from 30 km out.
        let nearBoston = Coordinate(latitude: 42.20, longitude: -71.25)
        XCTAssertTrue(route.isPlausible(for: SeenAircraft(coordinate: nearBoston, altitudeFeet: 2800, groundSpeedKnots: 180)))
    }

    func testARouteWithNoKnownPositionsIsNotJudged() {
        let route = RouteInfo(airline: nil, origin: AirportRef(icao: "EGLL", iata: nil),
                              destination: AirportRef(icao: "KJFK", iata: nil))
        XCTAssertTrue(route.isPlausible(near: Coordinate(latitude: -33.9, longitude: 151.2)))
        XCTAssertEqual(route.checked(near: nil), route)
    }

    func testAirportPositionsAreReadFromTheLookup() throws {
        let json = """
        {"response":{"flightroute":{"airline":{"name":"X"},
          "origin":{"icao_code":"KBOS","iata_code":"BOS","name":"Logan","municipality":"Boston","latitude":42.3643,"longitude":-71.0052},
          "destination":{"icao_code":"KPVC","iata_code":"PVC","name":"P","municipality":"Provincetown"}}}}
        """
        let decoded = try JSONDecoder().decode(ADSBDBRouteResponse.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.response.flightroute?.origin?.latitude, 42.3643)
        XCTAssertNil(decoded.response.flightroute?.destination?.longitude)
    }
}
