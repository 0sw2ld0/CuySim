import XCTest
@testable import CuySimCore

final class TouchInputTests: XCTestCase {
    func testOnlyBordersStartSystemGestures() {
        XCTAssertEqual(TouchInput.edge(at: CGPoint(x: 0.5, y: 0.99)), .bottom)
        XCTAssertEqual(TouchInput.edge(at: CGPoint(x: 0.9, y: 0)), .top)
        XCTAssertEqual(TouchInput.edge(at: CGPoint(x: 0.01, y: 0.5)), .left)
        XCTAssertEqual(TouchInput.edge(at: CGPoint(x: 1, y: 0.5)), .right)
        // La barra de pestañas y los botones de volver no son gestos del sistema.
        XCTAssertEqual(TouchInput.edge(at: CGPoint(x: 0.5, y: 0.94)), .none)
        XCTAssertEqual(TouchInput.edge(at: CGPoint(x: 0.08, y: 0.07)), .none)
    }

    func testTouchesStayOnScreen() {
        XCTAssertEqual(TouchInput.clamped(CGPoint(x: -0.2, y: 1.4)), CGPoint(x: 0, y: 1))
        for center in [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0.5, y: 0.5)] {
            for spread in [0.0, 0.3, 5] {
                let (a, b) = TouchInput.pair(around: center, spread: spread)
                XCTAssertLessThan(a.x, b.x)
                for point in [a, b] {
                    XCTAssertTrue((0.04...0.96).contains(point.x), "\(point)")
                    XCTAssertEqual(TouchInput.edge(at: point), .none)
                }
            }
        }
    }

    @MainActor func testUnknownSimulatorHasNoInput() { XCTAssertNil(TouchInput("no-existe")) }
}
