import XCTest
@testable import PointCloud

final class CloudShapeTests: XCTestCase {
    private let all: [(Int) -> CloudShape] = [
        { CloudShapes.stars(count: $0) }, { CloudShapes.globe(count: $0) },
        { CloudShapes.dome(count: $0) }, { CloudShapes.airliner(count: $0) },
        { CloudShapes.helicopter(count: $0) }, { CloudShapes.lightPlane(count: $0) },
        { CloudShapes.lightPlane(count: $0, lowWing: true) }, { CloudShapes.businessJet(count: $0) },
        { CloudShapes.logo(count: $0) },
    ]

    func testTheLogoIsFlatWithOneAmberPlaneAboveTheEyes() {
        let logo = CloudShapes.logo(count: 9_000)
        XCTAssertTrue(logo.points.allSatisfy { abs($0.z) <= 0.02 })
        let plane = logo.points.filter { $0.w == CloudTone.accent.rawValue }
        XCTAssertGreaterThan(plane.count, 800)
        // Up and to the right, where both eyes look.
        XCTAssertTrue(plane.allSatisfy { $0.x > 0.4 && $0.y > 0.1 })
        XCTAssertTrue(logo.points.filter { $0.w != CloudTone.accent.rawValue }.allSatisfy { $0.y < 0.1 })
    }

    /// A morph moves point i to point i, so a shape that came back short would
    /// leave the rest of the cloud with nowhere to go.
    func testEveryShapeHasExactlyThePointsAskedFor() {
        for make in all {
            for count in [1, 9_000, 16_000] { XCTAssertEqual(make(count).count, count) }
        }
    }

    func testEveryShapeFitsTheSameCamera() {
        for make in all {
            let shape = make(9_000)
            XCTAssertLessThan(shape.radius, 2.1, shape.name)
            XCTAssertGreaterThan(shape.radius, 0.8, shape.name)
            XCTAssertTrue(shape.points.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }, shape.name)
        }
    }

    func testTonesAreOneOfTheFourPaletteColours() {
        for make in all {
            XCTAssertTrue(make(9_000).points.allSatisfy { [0, 1, 2, 3].contains($0.w) })
        }
    }

    /// The same shape has to appear every time, or a cloud would settle somewhere
    /// slightly different on each launch.
    func testShapesAreTheSameOnEveryRun() {
        for make in all { XCTAssertEqual(make(4_000), make(4_000)) }
    }

    func testGlobeIsASphere() {
        let globe = CloudShapes.globe(count: 5_000)
        for p in globe.points {
            XCTAssertEqual((p.x * p.x + p.y * p.y + p.z * p.z).squareRoot(), 1, accuracy: 1e-4)
        }
    }

    func testDomeStaysAboveItsHorizon() {
        let dome = CloudShapes.dome(count: 9_000)
        XCTAssertTrue(dome.points.allSatisfy { $0.y >= -0.3501 })
        // The horizon ring is the brightest part, and there has to be one.
        let horizon = dome.points.filter { $0.w == CloudTone.bright.rawValue }
        XCTAssertGreaterThan(horizon.count, 1_000)
        XCTAssertTrue(horizon.allSatisfy { abs($0.y + 0.35) < 1e-4 })
    }

    func testAirlinerIsLongerThanTallAndSymmetric() {
        let plane = CloudShapes.airliner(count: 16_000)
        let xs = plane.points.map(\.x), ys = plane.points.map(\.y), zs = plane.points.map(\.z)
        XCTAssertGreaterThan(zs.max()! - zs.min()!, 3 * (ys.max()! - ys.min()!))
        XCTAssertEqual(xs.max()!, -xs.min()!, accuracy: 0.05)
        // Roughly as many points on each wing.
        let left = xs.filter { $0 < -0.2 }.count, right = xs.filter { $0 > 0.2 }.count
        XCTAssertEqual(Double(left) / Double(right), 1, accuracy: 0.1)
    }
}
