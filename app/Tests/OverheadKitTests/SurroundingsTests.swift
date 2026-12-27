import XCTest
@testable import OverheadKit

/// The fixtures here were written by a separate Python implementation of the
/// same formats, so these tests check the reading against an independent writer.
final class SurroundingsTests: XCTestCase {
    func testGzipOpensWhatAnotherToolPacked() throws {
        let packed = try XCTUnwrap(Data(base64Encoded:
            "H4sIAAAAAAAC/wvOrnTPScxLTlUoSk1MKVZIKs3MScnMS1coycxJLdZTCB7m8gB6ZGZhAAEAAA=="))
        XCTAssertTrue(Gzip.isGzip(packed))
        let text = String(decoding: try XCTUnwrap(Gzip.inflate(packed)), as: UTF8.self)
        XCTAssertEqual(text, String(repeating: "SkyGlance reads building tiles. ", count: 8))
        XCTAssertNil(Gzip.inflate(Data("not gzip at all, just some text".utf8)))
        XCTAssertNil(Gzip.inflate(packed.dropLast(12) + Data(repeating: 0, count: 12)))
    }

    /// Checked against the reference implementation of the Hilbert numbering.
    func testTileNumbersFollowTheHilbertCurve() {
        XCTAssertEqual(PMTiles.tileID(z: 0, x: 0, y: 0), 0)
        XCTAssertEqual(PMTiles.tileID(z: 1, x: 0, y: 0), 1)
        XCTAssertEqual(PMTiles.tileID(z: 1, x: 1, y: 0), 4)
        XCTAssertEqual(PMTiles.tileID(z: 1, x: 1, y: 1), 3)
        XCTAssertEqual(PMTiles.tileID(z: 1, x: 0, y: 1), 2)
        XCTAssertEqual(PMTiles.tileID(z: 2, x: 0, y: 0), 5)
        XCTAssertEqual(PMTiles.tileID(z: 3, x: 5, y: 2), 76)
        XCTAssertEqual(PMTiles.tileID(z: 14, x: 4823, y: 6156), 138_129_210)
    }

    func testIndexPageAndLookup() throws {
        let page = try XCTUnwrap(PMTiles.directory(try XCTUnwrap(Data(base64Encoded: "AwUECwEDAGTIAawCAQCJJw=="))))
        XCTAssertEqual(page, [
            PMTilesEntry(tileID: 5, runLength: 1, length: 100, offset: 0),
            PMTilesEntry(tileID: 9, runLength: 3, length: 200, offset: 100),
            PMTilesEntry(tileID: 20, runLength: 0, length: 300, offset: 5000),
        ])
        XCTAssertEqual(PMTiles.find(5, in: page)?.offset, 0)
        XCTAssertNil(PMTiles.find(4, in: page))
        XCTAssertNil(PMTiles.find(6, in: page), "a run of one covers only its own tile")
        XCTAssertEqual(PMTiles.find(11, in: page)?.tileID, 9, "the third tile of a run of three")
        XCTAssertNil(PMTiles.find(12, in: page))
        XCTAssertEqual(PMTiles.find(999, in: page)?.tileID, 20, "a further page covers everything after it")
        XCTAssertNil(PMTiles.directory(Data([200])))
    }

    func testHeaderIsReadAndOtherFilesRefused() {
        var bytes = [UInt8](repeating: 0, count: 127)
        bytes.replaceSubrange(0..<7, with: Array("PMTiles".utf8))
        bytes[7] = 3; bytes[8] = 127; bytes[16] = 0x34; bytes[17] = 0x37
        bytes[40] = 9; bytes[56] = 0; bytes[57] = 0x40
        bytes[97] = 2; bytes[98] = 2; bytes[101] = 14
        let header = PMTilesHeader(Data(bytes))
        XCTAssertEqual(header?.rootOffset, 127)
        XCTAssertEqual(header?.rootLength, 14_132)
        XCTAssertEqual(header?.leafOffset, 9)
        XCTAssertEqual(header?.dataOffset, 16_384)
        XCTAssertEqual(header?.maxZoom, 14)
        bytes[7] = 2
        XCTAssertNil(PMTilesHeader(Data(bytes)), "an older version of the format")
        XCTAssertNil(PMTilesHeader(Data(bytes.prefix(60))))
    }

    private var tile: Data {
        Data(base64Encoded: "GmIKDWJ1aWxkaW5nX3BhcnQSFRICAAAYAyINCfAuyAEaEAAAEA8ADxoFY2xhc3MaBmhlaWdodBoKbnVtX2Zsb29ycyINCgtyZXNpZGVudGlhbCIJGQAAAAAAgD5AIgIgBCiAIBqoAQoIYnVpbGRpbmcSIhIEAAABARgDIhgJyAHIARpQAABQTwAPCRQ7GhQAABQTAA8SFRICAgIYAyINCaAfoB8aKAAAKCcADxIVEgIAABgDIg0J8C7IARoQAAAQDwAPEg4SAgAAGAIiBgkCAgoEBBoFY2xhc3MaBmhlaWdodBoKbnVtX2Zsb29ycyINCgtyZXNpZGVudGlhbCIJGQAAAAAAgD5AIgIgBCiAIA==")!
    }

    /// The tile holds a "building_part" layer to skip, then three buildings and a
    /// line in the "building" layer: one with a height and a hole, one with only
    /// a number of floors, one with neither.
    func testBuildingsAreReadFromATile() {
        let (buildings, extent) = VectorTile.buildings(in: tile)
        XCTAssertEqual(extent, 4096)
        XCTAssertEqual(buildings.count, 3, "the line is not a building, and the other layer is not read")
        XCTAssertEqual(buildings[0].outline, [SIMD2(100, 100), SIMD2(140, 100), SIMD2(140, 140), SIMD2(100, 140)],
                       "the outer edge only, not the hole")
        XCTAssertEqual(buildings[0].height, 30.5)
        XCTAssertNil(buildings[0].floors)
        XCTAssertNil(buildings[1].height)
        XCTAssertEqual(buildings[1].floors, 4)
        XCTAssertEqual(buildings[1].outline.first, SIMD2(2000, 2000))
        XCTAssertNil(buildings[2].height)
        XCTAssertNil(buildings[2].floors)
        XCTAssertEqual(VectorTile.buildings(in: Data([1, 2, 3])).buildings.count, 0)
    }

    func testBuildingsArePlacedInMetresAndGivenAHeight() {
        // Tile 8192/8191 at zoom 14 has its top left corner just north of the
        // equator on the prime meridian, so the sums can be done by hand.
        let found = SurroundingsClient.buildings(inTile: tile, x: 8192, y: 8191,
                                                 around: Coordinate(latitude: 0.0215, longitude: 0.001))
        XCTAssertEqual(found.count, 3)
        XCTAssertEqual(found[0].height, 30.5)
        XCTAssertTrue(found[0].heightIsKnown)
        XCTAssertEqual(found[1].height, 4 * 3.2, accuracy: 1e-9)
        XCTAssertFalse(found[1].heightIsKnown)
        XCTAssertEqual(found[2].height, 6.5)
        // A tile at zoom 14 is 360/16384 degrees wide: 2,443 m at the equator, so
        // 40 of its 4,096 units are about 23.9 m.
        let side = found[0].outline[1].x - found[0].outline[0].x
        XCTAssertEqual(side, 40.0 / 4096 * 360 / 16384 * 111_200, accuracy: 0.01)
        XCTAssertEqual(found[0].area, side * side, accuracy: side * side * 0.01)
        XCTAssertLessThan(found[0].outline[0].y, found[1].outline[0].y + 2_000, "further down the tile is further south")
        XCTAssertGreaterThan(found[0].outline[0].y, found[1].outline[0].y)
    }

    func testTilesCoverTheReach() {
        let tiles = SurroundingsClient.tiles(around: Coordinate(latitude: 40.77, longitude: -74.02), reach: 3_000)
        XCTAssertTrue(tiles.contains { $0.x == 4823 && $0.y == 6156 })
        XCTAssertGreaterThanOrEqual(tiles.count, 9)
        XCTAssertLessThanOrEqual(tiles.count, 25)
    }

    func testAPlaceIsRoundedBeforeAnythingIsAskedFor() {
        let centre = SurroundingsClient.centre(for: Coordinate(latitude: 40.76931, longitude: -74.01687))
        XCTAssertEqual(centre.latitude, 40.77, accuracy: 1e-9)
        XCTAssertEqual(centre.longitude, -74.02, accuracy: 1e-9)
    }

    func testNewestReleaseIsReadFromTheListing() {
        let xml = "<ListBucketResult><Prefix>tiles/</Prefix><CommonPrefixes><Prefix>tiles/2026-11-18.0/</Prefix>"
            + "</CommonPrefixes><CommonPrefixes><Prefix>tiles/2026-12-16.0/</Prefix></CommonPrefixes>"
            + "<CommonPrefixes><Prefix>tiles/latest/</Prefix></CommonPrefixes></ListBucketResult>"
        XCTAssertEqual(SurroundingsClient.releases(inListing: xml), ["2026-11-18.0", "2026-12-16.0"])
        XCTAssertEqual(SurroundingsClient.releases(inListing: "<Error>AccessDenied</Error>"), [])
    }

    private func block(east: Double, north: Double, side: Double, height: Double, known: Bool = true) -> NearbyBuilding {
        NearbyBuilding(outline: [SIMD2(east, north), SIMD2(east + side, north),
                                 SIMD2(east + side, north + side), SIMD2(east, north + side)],
                       height: height, heightIsKnown: known)
    }

    func testAHigherEyeSeesALowerSkyline() {
        // A 40 m block 500 m east. From the street it stands up; from 90 m it is below you.
        let block = block(east: 500, north: -10, side: 20, height: 40)
        let street = Surroundings(buildings: [block], latitude: 0, longitude: 0, release: "test", eyeHeight: 2)
        let tower = Surroundings(buildings: [block], latitude: 0, longitude: 0, release: "test", eyeHeight: 90)
        XCTAssertGreaterThan(street.skyline.max() ?? 0, 3)
        XCTAssertEqual(tower.skyline.max() ?? 0, 0, accuracy: 0.001)
    }

    func testSkylineRisesWhereTheBuildingsAre() {
        // A 112 m tower 1 km due east, seen from 12 m up: atan(100 / 1010) is 5.65 degrees.
        let tower = block(east: 1_000, north: -10, side: 20, height: 112)
        let s = Surroundings(buildings: [tower], latitude: 0, longitude: 0, release: "test")
        XCTAssertEqual(s.skyline.count, 1_440)
        XCTAssertEqual(s.skylineElevation(bearingDegrees: 90), 5.65, accuracy: 0.05)
        XCTAssertEqual(s.skylineElevation(bearingDegrees: 450), 5.65, accuracy: 0.05)
        XCTAssertEqual(s.skylineElevation(bearingDegrees: 80), 0)
        XCTAssertEqual(s.skylineElevation(bearingDegrees: 270), 0)
        XCTAssertEqual(s.skylineElevation(bearingDegrees: -90), 0)
    }

    func testSkylineIgnoresWhatIsBelowTheEyeTooCloseOrTooFar() {
        let low = block(east: 500, north: 0, side: 30, height: 10)
        let home = block(east: -10, north: -10, side: 20, height: 80)
        let nextDoor = block(east: 100, north: -10, side: 20, height: 80)
        let far = block(east: 0, north: 9_000, side: 50, height: 300)
        let s = Surroundings(buildings: [low, home, nextDoor, far], latitude: 0, longitude: 0, release: "test")
        XCTAssertFalse(s.skyline.contains { $0 > 0 })
        XCTAssertFalse(s.hasSkyline)
    }

    func testSkylineIsSeenFromWhereTheObserverReallyIs() {
        // The same tower, but the observer stands 400 m east of the rounded centre,
        // so it is 610 m off: atan(100 / 610) is 9.31 degrees.
        let tower = block(east: 1_000, north: -10, side: 20, height: 112)
        let s = Surroundings(buildings: [tower], latitude: 0, longitude: 0, release: "test",
                             observerOffset: SIMD2(400, 0))
        XCTAssertEqual(s.skylineElevation(bearingDegrees: 90), 9.31, accuracy: 0.05)
    }

    func testAnObserverWhoHasNotSaidIsTakenToSeeOverTheirNeighbours() {
        // Ten neighbours of 30 m, and a 130 m tower a kilometre east.
        let street = (0..<10).map { block(east: Double($0) * 30 - 150, north: 200, side: 20, height: 30) }
        let tower = block(east: 1_000, north: -10, side: 20, height: 130)
        let s = Surroundings(buildings: street + [tower], latitude: 0, longitude: 0, release: "test")
        // From 30 m up the street hides nothing, and the tower stands atan(100 / 1010) = 5.65 degrees.
        XCTAssertEqual(s.skylineElevation(bearingDegrees: 0), 0, accuracy: 1e-6)
        XCTAssertEqual(s.skylineElevation(bearingDegrees: 90), 5.65, accuracy: 0.05)
        // With nothing near, the fourth floor.
        let alone = Surroundings(buildings: [tower], latitude: 0, longitude: 0, release: "test")
        XCTAssertEqual(alone.skylineElevation(bearingDegrees: 90), 6.67, accuracy: 0.05)
    }

    func testSkylineNeverWallsOffTheSky() {
        let cliff = block(east: -40, north: 500, side: 80, height: 400)
        let s = Surroundings(buildings: [cliff], latitude: 0, longitude: 0, release: "test")
        let top = s.skylineElevation(bearingDegrees: 0)
        XCTAssertLessThan(top, 18)
        XCTAssertGreaterThan(top, 17)
    }

    func testTallerTowersStillStandTallerUnderTheLimit() {
        XCTAssertEqual(Surroundings.eased(6), 6)
        XCTAssertLessThan(Surroundings.eased(15), Surroundings.eased(25))
        XCTAssertLessThan(Surroundings.eased(25), Surroundings.eased(60))
        XCTAssertLessThan(Surroundings.eased(89), 18)
    }

    func testABuildingAcrossNorthRaisesBothSidesOfIt() {
        let wide = block(east: -100, north: 400, side: 200, height: 60)
        let s = Surroundings(buildings: [wide], latitude: 0, longitude: 0, release: "test")
        XCTAssertGreaterThan(s.skylineElevation(bearingDegrees: 359), 3)
        XCTAssertGreaterThan(s.skylineElevation(bearingDegrees: 1), 3)
    }

    func testPointsSitOnBuildingsAndAreTheSameEveryTime() {
        let a = block(east: 100, north: 100, side: 50, height: 40)
        let b = block(east: -300, north: 200, side: 20, height: 10, known: false)
        let shed = block(east: 0, north: 50, side: 3, height: 3)
        let s = Surroundings(buildings: [a, b, shed], latitude: 1, longitude: 2, release: "test", pointCount: 500)
        XCTAssertEqual(s.points.count, 1_500)
        XCTAssertEqual(s.buildingCount, 3)
        XCTAssertEqual(s.knownHeightShare, 2.0 / 3, accuracy: 1e-9)
        var onTall = 0
        for i in stride(from: 0, to: s.points.count, by: 3) {
            let x = Double(s.points[i]), y = Double(s.points[i + 1]), z = Double(s.points[i + 2])
            let inA = (100...150.01).contains(x) && (100...150.01).contains(y) && z <= 40.01
            let inB = (-300.01...(-280)).contains(x) && (200...220.01).contains(y) && z <= 10.01
            XCTAssertTrue(inA || inB, "a point off the buildings, or on the shed: \(x), \(y), \(z)")
            if inA { onTall += 1 }
        }
        XCTAssertGreaterThan(onTall, 400, "the big tall building gets most of the points")
        XCTAssertEqual(s, Surroundings(buildings: [a, b, shed], latitude: 1, longitude: 2, release: "test", pointCount: 500))
        let again = try? JSONDecoder().decode(Surroundings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(again, s)
    }

    func testNoBuildingsIsNotAnError() {
        let s = Surroundings(buildings: [], latitude: 0, longitude: 0, release: "test")
        XCTAssertTrue(s.points.isEmpty)
        XCTAssertFalse(s.hasSkyline)
        XCTAssertEqual(s.skylineElevation(bearingDegrees: 10), 0)
    }
}
