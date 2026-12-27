import XCTest
@testable import OverheadKit

private let observer = Coordinate(latitude: 51.47, longitude: -0.4543)

private func make(_ hex: String, northKm: Double = 0, eastKm: Double = 0, altitudeFeet: Double,
                  category: String? = "A3", type: String? = "A320", squawk: String? = nil,
                  knots: Double? = nil, track: Double? = nil,
                  correction: Double = 0) -> Sighting {
    let lat = observer.latitude + northKm / 111.195
    let lon = observer.longitude + eastKm / (111.195 * cos(observer.latitude * .pi / 180))
    var fields: [String: Any] = ["hex": hex, "lat": lat, "lon": lon, "alt_baro": altitudeFeet]
    fields["category"] = category
    fields["t"] = type
    fields["squawk"] = squawk
    fields["gs"] = knots
    fields["track"] = track
    let data = try! JSONSerialization.data(withJSONObject: fields)
    let aircraft = try! JSONDecoder().decode(Aircraft.self, from: data)
    return Sighting(aircraft: aircraft, observer: observer, sources: ["test"],
                    heightCorrectionFeet: correction)!
}

private func sky(cloud: Int = 0, visibility: Double = 20_000, daylight: Bool = true) -> SkyConditions {
    SkyConditions(cloudCoverPercent: cloud, visibilityMetres: visibility,
                  isDaylight: daylight, fetchedAt: Date())
}

final class BestInViewTests: XCTestCase {

    /// The case this exists for: the panel used to say "Nothing worth looking at" here.
    func testAnAirlinerLowOnApproachIsWorthLookingAt() {
        let landing = make("aaa111", eastKm: 2.5, altitudeFeet: 975)
        let best = BestInView.pick(from: [landing], conditions: sky())
        XCTAssertEqual(best?.sighting.id, "aaa111")
        XCTAssertNil(best?.obstruction)
    }

    func testNothingIsPickedWhenEverythingIsADot() {
        let far = make("aaa111", eastKm: 40, altitudeFeet: 30_000)
        let cessna = make("bbb222", eastKm: 6, altitudeFeet: 2000, category: "A1", type: "C172")
        XCTAssertNil(BestInView.pick(from: [far, cessna], conditions: sky()))
    }

    func testBehindTheHouseIsNotInView() {
        XCTAssertNil(BestInView.pick(from: [make("aaa111", eastKm: 5, altitudeFeet: 100)],
                                     conditions: sky()))
    }

    func testSizeCountsAsWellAsDistance() {
        let cessna = make("bbb222", eastKm: 3, altitudeFeet: 1500, category: "A1", type: "C172")
        let heavy = make("ccc333", eastKm: 6, altitudeFeet: 3000, category: "A5", type: "B77W")
        XCTAssertEqual(BestInView.pick(from: [cessna, heavy], conditions: sky())?.sighting.id, "ccc333")
    }

    func testARareTypeBeatsACloserOrdinaryOne() {
        let ordinary = make("aaa111", eastKm: 4, altitudeFeet: 3000)
        let jumbo = make("ddd444", eastKm: 9, altitudeFeet: 5000, category: "A5", type: "B744")
        XCTAssertEqual(BestInView.pick(from: [ordinary, jumbo], conditions: sky())?.sighting.id, "ddd444")
    }

    func testATypeNewToTheLogbookIsPreferred() {
        let usual = make("aaa111", eastKm: 5, altitudeFeet: 3000)
        let new = make("eee555", eastKm: 5.5, altitudeFeet: 3000, type: "BCS3")
        let best = BestInView.pick(from: [usual, new], conditions: sky(),
                                   isNewType: { $0.typeCode == "BCS3" })
        XCTAssertEqual(best?.sighting.id, "eee555")
    }

    func testAnEmergencyComesFirst() {
        let close = make("aaa111", eastKm: 2, altitudeFeet: 1500, category: "A5", type: "B744")
        let mayday = make("fff666", eastKm: 25, altitudeFeet: 9000, squawk: "7700")
        XCTAssertEqual(BestInView.pick(from: [close, mayday], conditions: sky())?.sighting.id, "fff666")
    }

    func testStaysWithTheCurrentOneUntilSomethingIsClearlyBetter() {
        let current = make("aaa111", eastKm: 5.0, altitudeFeet: 3000)
        let slightlyCloser = make("bbb222", eastKm: 4.6, altitudeFeet: 3000)
        let muchCloser = make("ccc333", eastKm: 2.5, altitudeFeet: 3000)
        func pick(_ s: [Sighting]) -> String? {
            BestInView.pick(from: s, conditions: sky(), keeping: "aaa111")?.sighting.id
        }
        XCTAssertEqual(pick([current, slightlyCloser]), "aaa111")
        XCTAssertEqual(pick([current, muchCloser]), "ccc333")
        XCTAssertEqual(pick([slightlyCloser]), "bbb222", "one that has left can't be kept")
    }

    func testUnderTheCloudBeatsABetterOneAboveIt() {
        let above = make("aaa111", eastKm: 3, altitudeFeet: 9000, category: "A5", type: "B744")
        let below = make("bbb222", eastKm: 6, altitudeFeet: 2000)
        let best = BestInView.pick(from: [above, below], conditions: sky(cloud: 100))
        XCTAssertEqual(best?.sighting.id, "bbb222")
        XCTAssertNil(best?.obstruction)
    }

    func testSaysWhyWhenNothingCanBeSeen() {
        let s = make("aaa111", eastKm: 3, altitudeFeet: 5000)
        func reason(_ c: SkyConditions) -> String? {
            BestInView.pick(from: [s], conditions: c)?.obstruction
        }
        XCTAssertEqual(reason(sky(daylight: false)), "too dark to see")
        XCTAssertEqual(reason(sky(cloud: 100)), "too cloudy to see")
        XCTAssertEqual(reason(sky(visibility: 2000)), "too hazy to see")
    }

    /// Weather models that cap visibility at 10 km must not hide a heavy at 12.
    func testCappedVisibilityIsNotHaze() {
        let heavy = make("aaa111", eastKm: 12, altitudeFeet: 5000, category: "A5", type: "B77W")
        XCTAssertNil(sky(visibility: 10_000).obstruction(of: heavy))
    }

    /// Madrid, 2026-12-26: aircraft on the runway were reported at 1,400 ft and drawn 70° up.
    func testHeightIsMeasuredFromTheGroundYouStandOn() {
        var madrid = sky()
        madrid.groundElevationMetres = 609
        madrid.seaLevelPressureHPa = 1033
        XCTAssertEqual(madrid.heightCorrectionFeet, -1459, accuracy: 1)
        XCTAssertEqual(sky().heightCorrectionFeet, 0)

        let landed = make("aaa111", eastKm: 0.4, altitudeFeet: 1400,
                          correction: madrid.heightCorrectionFeet)
        XCTAssertEqual(landed.elevationDegrees, 0)
        XCTAssertNil(BestInView.pick(from: [landed], conditions: madrid))

        let onFinal = make("bbb222", eastKm: 3, altitudeFeet: 2459,
                           correction: madrid.heightCorrectionFeet)
        XCTAssertEqual(onFinal.heightFeet, 1000, accuracy: 1)
        XCTAssertEqual(onFinal.altitudeFeet, 2459, "what it reports is still what is shown")
        XCTAssertEqual(onFinal.elevationDegrees, 5.8, accuracy: 0.1)
    }

    /// Near sea level under high pressure, an aircraft on approach reports less than zero.
    func testANegativeAltitudeIsCorrectedRatherThanDropped() {
        let s = make("aaa111", eastKm: 1, altitudeFeet: -100, correction: 325)
        XCTAssertEqual(s.heightFeet, 225, accuracy: 0.1)
        XCTAssertEqual(s.altitudeFeet, 0)
    }

    func testMissingWeatherHidesNothing() {
        XCTAssertNil(BestInView.pick(from: [make("aaa111", eastKm: 3, altitudeFeet: 3000)],
                                     conditions: nil)?.obstruction)
    }

    func testMenuBarCountsDownOnlyToARealFlyover() {
        func text(_ s: Sighting) -> String {
            menuBarSummary(totalCount: 9, headline: s, isStale: false, hasError: false)
        }
        // Heading straight here from 5 km west, high enough to pass overhead.
        let flyover = make("aaa111", eastKm: -5, altitudeFeet: 6000, knots: 250, track: 90)
        XCTAssertTrue(flyover.isComingOver)
        XCTAssertTrue(text(flyover).hasSuffix("s"), text(flyover))
        // Passing 6 km to the north: closest in under a minute, but never overhead.
        let passing = make("bbb222", northKm: 6, eastKm: -4, altitudeFeet: 3000, knots: 250, track: 90)
        XCTAssertGreaterThan(passing.closestApproach?.secondsAway ?? 0, 0)
        XCTAssertEqual(text(passing), "9 · A320 \(passing.lookDirection)")
    }
}
