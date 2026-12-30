import XCTest
@testable import PointCloud

final class CloudCameraTests: XCTestCase {
    func testTheMiddleOfAShapeIsTheMiddleOfTheView() {
        let p = CloudCamera.project(SIMD3(0, 0, 0), yaw: 1.2, pitch: 0.4, aspect: 2)
        XCTAssertEqual(p.x, 0, accuracy: 1e-6)
        XCTAssertEqual(p.y, 0, accuracy: 1e-6)
        XCTAssertEqual(p.depth, CloudCamera.distance, accuracy: 1e-6)
    }

    /// Looking down on a shape, its far side rises up the view and its near side drops.
    func testLookingDownLiftsTheFarSide() {
        let far = CloudCamera.project(SIMD3(0, 0, 1), yaw: 0, pitch: 0.5, aspect: 1)
        let near = CloudCamera.project(SIMD3(0, 0, -1), yaw: 0, pitch: 0.5, aspect: 1)
        XCTAssertGreaterThan(far.y, 0)
        XCTAssertLessThan(near.y, 0)
        XCTAssertGreaterThan(far.depth, near.depth)
    }

    func testAWiderViewSqueezesAcrossOnly() {
        let square = CloudCamera.project(SIMD3(1, 0.5, 0), yaw: 0, pitch: 0, aspect: 1)
        let wide = CloudCamera.project(SIMD3(1, 0.5, 0), yaw: 0, pitch: 0, aspect: 2)
        XCTAssertEqual(wide.x, square.x / 2, accuracy: 1e-6)
        XCTAssertEqual(wide.y, square.y, accuracy: 1e-6)
    }

    /// An aircraft drawn over the dome has to sit on the dome's own points.
    func testDomePointsLieOnTheDomeShape() {
        let east = CloudCamera.domePoint(bearingDegrees: 90, elevationDegrees: 0)
        XCTAssertEqual(east.x, 1, accuracy: 1e-5)
        XCTAssertEqual(east.z, 0, accuracy: 1e-5)
        let north = CloudCamera.domePoint(bearingDegrees: 0, elevationDegrees: 0)
        XCTAssertEqual(north.z, 1, accuracy: 1e-5)
        let top = CloudCamera.domePoint(bearingDegrees: 200, elevationDegrees: 90)
        XCTAssertEqual(top.x, 0, accuracy: 1e-5)
        XCTAssertEqual(top.y, 1 - CloudShapes.domeDrop, accuracy: 1e-5)

        let horizon = CloudShapes.dome(count: 4_000).points.filter { $0.w == CloudTone.bright.rawValue }
        XCTAssertFalse(horizon.isEmpty)
        for p in horizon {
            XCTAssertEqual(p.y, -CloudShapes.domeDrop, accuracy: 1e-5)
            XCTAssertEqual((p.x * p.x + p.z * p.z).squareRoot(), 1, accuracy: 1e-4)
        }
    }

    func testTheHorizonStaysAlongTheBottom() {
        let shape = CloudShapes.horizon(count: 9_000)
        XCTAssertEqual(shape.count, 9_000)
        XCTAssertTrue(shape.points.allSatisfy { $0.y >= -1.3 && $0.y < -1.05 })
        XCTAssertLessThan(shape.points.map(\.x).min() ?? 0, -3.3)
        XCTAssertGreaterThan(shape.points.map(\.x).max() ?? 0, 3.3)
        XCTAssertEqual(shape, CloudShapes.horizon(count: 9_000))
    }

    func testATownKeepsItsPlanAndFillsAnyCount() {
        // Three buildings: one east, one north and tall, one at the centre.
        let scattered: [Float] = [1_000, 0, 10, 0, 2_000, 100, 0, 0, 5]
        let town = CloudShapes.town(count: 300, scattered: scattered, radius: 1)
        XCTAssertEqual(town.count, 300)
        // East is to the right, north is away, and nothing lies outside the radius.
        XCTAssertEqual(town.points[0].x, 0.5, accuracy: 1e-5)
        XCTAssertEqual(town.points[1].z, 1, accuracy: 1e-5)
        XCTAssertTrue(town.points.allSatisfy { ($0.x * $0.x + $0.z * $0.z).squareRoot() <= 1 + 1e-5 })
        XCTAssertGreaterThan(town.points[1].y, town.points[0].y)
        XCTAssertEqual(CloudShapes.town(count: 50, scattered: []).count, 0)
        XCTAssertEqual(CloudShapes.mac(count: 900).count, 900)
    }

    func testASkylineStandsOnTheBottomEdgeAndFollowsItsOutline() {
        // Flat on the left half, a tower on the right half.
        let shape = CloudShapes.skyline(count: 4_000, heights: [0.1, 0.1, 0.6, 0.6], halfWidth: 2)
        XCTAssertEqual(shape.count, 4_000)
        let bottom = CloudCamera.project(SIMD3(0, CloudShapes.floor, 0), yaw: 0, pitch: 0, aspect: 2)
        XCTAssertEqual(bottom.y, -1, accuracy: 1e-5, "the floor is the bottom edge of the view")
        let left = shape.points.filter { $0.x < 0 }, right = shape.points.filter { $0.x >= 0 }
        XCTAssertLessThanOrEqual(left.map(\.y).max() ?? 9, CloudShapes.floor + 0.1 + 1e-5)
        XCTAssertEqual(right.map(\.y).max() ?? 0, CloudShapes.floor + 0.6, accuracy: 1e-4)
        XCTAssertTrue(shape.points.allSatisfy { $0.y >= CloudShapes.floor - 1e-5 && abs($0.x) <= 2 })
        XCTAssertEqual(CloudShapes.skyline(count: 10, heights: [], halfWidth: 2).count, 0)
    }
}
