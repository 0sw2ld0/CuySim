import XCTest
@testable import CuySimCore

final class GesturesTests: XCTestCase {
    private let phone = ScreenSize(pixels: CGSize(width: 1206, height: 2622), scale: 3)

    func testCoordinatesInEveryUnit() throws {
        let middle = CGPoint(x: 0.5, y: 0.5)
        XCTAssertEqual(try phone.normalized(CGPoint(x: 201, y: 437), .points), middle)
        XCTAssertEqual(try phone.normalized(CGPoint(x: 603, y: 1311), .pixels), middle)
        XCTAssertEqual(try phone.normalized(CGPoint(x: 50, y: 50), .percent), middle)
        // Los bordes son parte de la pantalla: ahí empiezan los gestos del sistema.
        XCTAssertEqual(try phone.normalized(CGPoint(x: 402, y: 874), .points), CGPoint(x: 1, y: 1))
    }

    func testRejectsPointsOffScreen() {
        XCTAssertThrowsError(try phone.normalized(CGPoint(x: 403, y: 10), .points))
        XCTAssertThrowsError(try phone.normalized(CGPoint(x: -1, y: 10), .points))
        XCTAssertThrowsError(try phone.normalized(CGPoint(x: 10, y: 101), .percent))
        XCTAssertThrowsError(try phone.normalized(CGPoint(x: Double.nan, y: 10), .pixels))
    }

    func testDirectionsFollowTheFinger() {
        XCTAssertLessThan(TouchInput.Direction.up.end.y, TouchInput.Direction.up.start.y)
        XCTAssertGreaterThan(TouchInput.Direction.right.end.x, TouchInput.Direction.right.start.x)
        for direction in TouchInput.Direction.allCases {
            // Lejos del borde, para no abrir gestos del sistema.
            XCTAssertEqual(TouchInput.edge(at: direction.start), .none, direction.rawValue)
        }
    }

    func testPinchKeepsTheScaleAndFits() throws {
        for scale in [0.125, 0.5, 1, 1.5, 2, 8] {
            let (from, to) = try TouchInput.spreads(scale)
            XCTAssertEqual(to / from, scale, accuracy: 0.0001)
            for spread in [from, to] { XCTAssertTrue((0.04...0.9).contains(spread), "\(scale): \(spread)") }
        }
        XCTAssertThrowsError(try TouchInput.spreads(0))
        XCTAssertThrowsError(try TouchInput.spreads(9))
        XCTAssertThrowsError(try TouchInput.spreads(.nan))
    }

    func testOnlyPhoneButtonsLackAKeyCode() {
        XCTAssertEqual(TouchInput.Key.allCases.filter { $0.usage == nil }, [.home, .lock])
        XCTAssertEqual(Set(TouchInput.Key.allCases.compactMap(\.usage)).count, TouchInput.Key.allCases.count - 2)
    }
}
