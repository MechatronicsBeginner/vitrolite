import XCTest
@testable import VitroliteCore

final class VehicleMarkTests: XCTestCase {
    func testPointerSitsOnTheBadgeEdge() {
        func edge(_ degrees: Double, corner: Double) -> Double { Badge.edge(width: 40, height: 20, corner: corner, degrees: degrees) }
        for corner in [0.0, 4, 10] {
            for (degrees, distance) in [(0.0, 10.0), (90, 20), (180, 10), (270, 20), (360, 10)] {
                XCTAssertEqual(edge(degrees, corner: corner), distance, accuracy: 0.01, "\(degrees) degrees, corner \(corner)")
            }
        }
        // Towards a square corner, then the same way on a pill, whose end is a circle of radius 10 centred 10 from the middle.
        let toCorner = atan2(20, 10) * 180 / Double.pi
        XCTAssertEqual(edge(toCorner, corner: 0), hypot(20, 10), accuracy: 0.01)
        XCTAssertEqual(edge(toCorner, corner: 10), 20 * sin(toCorner * .pi / 180), accuracy: 0.01)
        XCTAssertEqual(edge(toCorner, corner: 10), edge(360 - toCorner, corner: 10), accuracy: 0.01)
    }

    func testPicturesShrinkWhenZoomedOutUnlessSelected() {
        XCTAssertTrue(VehicleKind.showsPicture(zoom: 14, selected: false))
        XCTAssertFalse(VehicleKind.showsPicture(zoom: 11.5, selected: false))
        XCTAssertTrue(VehicleKind.showsPicture(zoom: 11.5, selected: true))
    }

    func testEachKindHasItsOwnPicture() {
        XCTAssertEqual(Set([VehicleKind.train, .streetcar, .bus].map(\.symbol)).count, 3)
    }
}
