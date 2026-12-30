import XCTest
@testable import PointCloud

final class FleetTests: XCTestCase {
    func testEveryModelHasItsPointsAndFitsTheCamera() {
        for model in FleetModel.allCases {
            for count in [1, 3_200, 9_000] { XCTAssertEqual(CloudShapes.fleet(model, count: count).count, count) }
            let shape = CloudShapes.fleet(model, count: 9_000)
            XCTAssertLessThanOrEqual(shape.radius, 1.2, model.rawValue)
            XCTAssertGreaterThan(shape.radius, 0.8, model.rawValue)
            XCTAssertTrue(shape.points.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }, model.rawValue)
            XCTAssertTrue(shape.points.allSatisfy { [0, 1, 2, 3].contains($0.w) }, model.rawValue)
            XCTAssertEqual(shape, CloudShapes.fleet(model, count: 9_000), model.rawValue)
        }
    }

    func testEveryModelIsTheSameOnBothSides() {
        for model in FleetModel.allCases {
            let points = CloudShapes.fleet(model, count: 9_000).points
            let left = points.filter { $0.x < -0.02 }.count, right = points.filter { $0.x > 0.02 }.count
            XCTAssertEqual(Double(left), Double(right), accuracy: 450, model.rawValue)
        }
    }

    /// What makes each one itself.
    func testTheJumboHasAHumpAtTheFrontOnly() {
        let points = CloudShapes.fleet(.jumbo, count: 16_000).points
        let body = points.filter { abs($0.x) < 0.03 }
        let front = body.filter { $0.z > 0.45 && $0.z < 0.8 }.map(\.y).max() ?? 0
        let middle = body.filter { $0.z > -0.3 && $0.z < 0.1 && $0.w != CloudTone.bright.rawValue }.map(\.y).max() ?? 0
        XCTAssertGreaterThan(front, middle * 1.4)
    }

    func testConcordeIsADeltaWithNoTailplane() {
        let f = Fleet.airframe(.concorde)
        XCTAssertEqual(f.wings.count, 1)
        XCTAssertGreaterThan(f.wings[0].rootChord, f.wings[0].span)
    }

    func testEngineCountsAreRight() {
        func engines(_ m: FleetModel) -> Int { Fleet.airframe(m).pods.reduce(0) { $0 + ($1.x == 0 ? 1 : 2) } }
        XCTAssertEqual(engines(.narrowBody), 2)
        XCTAssertEqual(engines(.jumbo), 4)
        XCTAssertEqual(engines(.superJumbo), 4)
        XCTAssertEqual(engines(.trijet), 3)
        XCTAssertEqual(engines(.mriya), 6)
        XCTAssertEqual(engines(.hercules), 4)
        XCTAssertEqual(engines(.constellation), 4)
        XCTAssertEqual(Fleet.airframe(.constellation).fins.reduce(0) { $0 + ($1.x == 0 ? 1 : 2) }, 3)
        XCTAssertEqual(Fleet.airframe(.chinook).rotors.count, 2)
    }

    func testTheSuperJumboIsWiderThanItIsLong() {
        let f = Fleet.airframe(.superJumbo)
        XCTAssertGreaterThan(f.wings[0].span, f.body!.length)
    }
}
