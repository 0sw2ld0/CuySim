import CoreGraphics
import SimulatorScreen
import XCTest
@testable import CuySimCore

final class OrientationTests: XCTestCase {
    /// 4 × 6 con un píxel rojo arriba a la izquierda y uno azul arriba a la derecha.
    private func sample() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 4, height: 6, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: Frame.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(Frame.color(1, 1, 1)); context.fill(CGRect(x: 0, y: 0, width: 4, height: 6))
        context.setFillColor(Frame.color(1, 0, 0)); context.fill(CGRect(x: 0, y: 5, width: 1, height: 1))
        context.setFillColor(Frame.color(0, 0, 1)); context.fill(CGRect(x: 3, y: 5, width: 1, height: 1))
        return try XCTUnwrap(context.makeImage())
    }

    func testImageAndTouchesAgree() throws {
        let image = try sample()
        for orientation in ScreenOrientation.allCases {
            let upright = try orientation.upright(image)
            XCTAssertEqual(CGSize(width: upright.width, height: upright.height), orientation.size(CGSize(width: 4, height: 6)))
            // Cada punto de la imagen derecha lleva al píxel del mismo color en la vertical.
            for y in 0..<upright.height {
                for x in 0..<upright.width {
                    let native = orientation.native(CGPoint(x: (Double(x) + 0.5) / Double(upright.width), y: (Double(y) + 0.5) / Double(upright.height)))
                    XCTAssertEqual(PixelColor(upright, x: x, y: y), PixelColor(image, x: Int(native.x * 4), y: Int(native.y * 6)), "\(orientation) \(x),\(y)")
                }
            }
        }
    }

    func testTopOfPhoneGoesToTheNamedSide() throws {
        let left = try ScreenOrientation.left.upright(sample()), right = try ScreenOrientation.right.upright(sample())
        XCTAssertEqual(PixelColor(left, x: 0, y: 3)?.hex, "#FF0000", "arriba a la izquierda pasa a abajo a la izquierda")
        XCTAssertEqual(PixelColor(right, x: 5, y: 0)?.hex, "#FF0000", "arriba a la izquierda pasa a arriba a la derecha")
    }

    func testEdges() {
        XCTAssertEqual(ScreenOrientation.portrait.native(.bottom), .bottom)
        // El gesto de inicio nace en el borde físico izquierdo o derecho.
        XCTAssertEqual(ScreenOrientation.left.native(.bottom), .left)
        XCTAssertEqual(ScreenOrientation.right.native(.bottom), .right)
        XCTAssertEqual(ScreenOrientation.upsideDown.native(.top), .bottom)
        XCTAssertEqual(ScreenOrientation.left.native(.none), .none)
        XCTAssertEqual(TouchInput.edge(at: CGPoint(x: 0.5, y: 0.96), landscape: true), .bottom)
        XCTAssertEqual(TouchInput.edge(at: CGPoint(x: 0.5, y: 0.96)), .none)
        XCTAssertEqual(TouchInput.edge(at: CGPoint(x: 0.02, y: 0.5), landscape: true), .none)
    }

    func testTurning() {
        XCTAssertEqual(ScreenOrientation.portrait.turned(left: true, isPad: false), .left)
        XCTAssertEqual(ScreenOrientation.left.turned(left: true, isPad: false), .right, "un iPhone no se pone cabeza abajo")
        XCTAssertEqual(ScreenOrientation.left.turned(left: true, isPad: true), .upsideDown)
        XCTAssertEqual(ScreenOrientation.portrait.turned(left: false, isPad: true), .right)
        XCTAssertEqual(ScreenOrientation(screen: 4), .left)
        XCTAssertEqual(ScreenOrientation(screen: 0), .portrait)
        XCTAssertEqual(ScreenSize(pixels: CGSize(width: 1206, height: 2622), scale: 3).turned(.right).pixels, CGSize(width: 2622, height: 1206))
    }
}
