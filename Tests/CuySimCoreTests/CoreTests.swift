import CoreGraphics
import XCTest
@testable import CuySimCore

final class CoreTests: XCTestCase {
    /// Pantalla de un color, con esquinas redondeadas transparentes y un recuadro opcional.
    private func screen(_ w: Int = 400, _ h: Int = 800, radius: CGFloat = 0, box: CGRect? = nil) -> CGImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: w, height: h),
                         cornerWidth: radius, cornerHeight: radius, transform: nil))
        c.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        c.fillPath()
        if let box { c.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)); c.fill(box) }
        return c.makeImage()!
    }

    func testParsesDevicesWithBootedFirst() throws {
        let json = #"{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-5":[{"udid":"A","name":"iPad","state":"Shutdown"},{"udid":"B","name":"iPhone","state":"Booted"}]}}"#
        let devices = try Simctl.parseDevices(Data(json.utf8))
        XCTAssertEqual(devices.map(\.udid), ["B", "A"])
        XCTAssertEqual(devices[0].runtime, "iOS 26.5")
    }

    func testCoordinates() {
        XCTAssertEqual(Coordinate("-12.0464, -77.0428")?.simctl, "-12.046400,-77.042800")
        XCTAssertNil(Coordinate("91, 0"))
        XCTAssertNil(Coordinate("nan, 0"))
        XCTAssertNil(Coordinate("Lima"))
    }

    func testRouteSeparatesNegativeLatitudesFromOptions() throws {
        let points = [try XCTUnwrap(Coordinate("-12, -77")), try XCTUnwrap(Coordinate("-13, -77"))]
        XCTAssertEqual(Simctl.routeArguments("U", points, speed: 5),
                       ["location", "U", "start", "--speed=5.0", "--", "-12.000000,-77.000000", "-13.000000,-77.000000"])
    }

    func testMovesInMeters() throws {
        let start = try XCTUnwrap(Coordinate("-12, -77"))
        let end = start.moved(east: 100, north: 100)
        XCTAssertEqual(end.latitude, -12 + 100 / 111_320, accuracy: 1e-9)
        XCTAssertGreaterThan(end.longitude - start.longitude, end.latitude - start.latitude)
        XCTAssertLessThan(try XCTUnwrap(Coordinate("0, 180")).moved(east: 10, north: 0).longitude, 0)
    }

    func testGPXPrefersTrackAndRejectsEmpty() throws {
        let gpx = #"<gpx><wpt lat="1" lon="1"/><trk><trkseg><trkpt lat="2" lon="3"/><trkpt lat="4" lon="5"/></trkseg></trk></gpx>"#
        XCTAssertEqual(try GPX.parse(Data(gpx.utf8)).map(\.latitude), [2, 4])
        XCTAssertThrowsError(try GPX.parse(Data("<gpx/>".utf8)))
    }

    func testRadiusComesFromTransparentCorners() throws {
        XCTAssertEqual(try Frame.screenRadius(screen(radius: 60)), 60, accuracy: 5)
        XCTAssertEqual(try Frame.screenRadius(screen()), 0)
    }

    func testFrameSurroundsScreen() throws {
        let shot = screen(radius: 60)
        let framed = try Frame.render(shot, background: .transparent)
        XCTAssertGreaterThan(framed.width, shot.width)
        XCTAssertEqual(framed.width - shot.width, framed.height - shot.height)
        let pixels = try Pixels(framed)
        XCTAssertEqual(pixels.bytes[3], 0, "la esquina exterior es transparente")
        XCTAssertGreaterThan(try Frame.render(shot, background: .white).width, framed.width)
    }

    /// Con la pantalla quieta se muestra una sola imagen y se captura poco; en movimiento, mucho más.
    @MainActor func testLiveFeedOnlyWorksHardWhileMoving() async throws {
        actor Source {
            let still: Data, frames: [Data]
            var index = 0
            init(still: Data, frames: [Data]) { self.still = still; self.frames = frames }
            func next(_ device: String) -> Data {
                index += 1
                return device == "quieto" ? still : frames[index % frames.count]
            }
        }
        let images = try (1...5).map { try ImageFile.png(screen(40, 80, box: CGRect(x: 0, y: 0, width: $0 * 5, height: 10))) }
        let source = Source(still: images[0], frames: images)
        @MainActor @Sendable func measure(_ device: String) async throws -> (frames: Int, captures: Int) {
            let feed = LiveFeed(workers: 3, screen: { _ in nil }) { id in
                try await Task.sleep(for: .milliseconds(100))
                return await source.next(id)
            }
            var frames = 0
            let task = Task {
                await feed.run(device: { device }, pace: { .visible }, onFrame: { _, _, _ in frames += 1 }, onError: { _, _ in })
            }
            try await Task.sleep(for: .seconds(2))   // agota el movimiento inicial
            let before = feed.captures, shown = frames
            try await Task.sleep(for: .seconds(1))
            task.cancel()
            return (device == "quieto" ? frames : frames - shown, feed.captures - before)
        }
        async let still = measure("quieto"), moving = measure("mueve")
        let (a, b) = try await (still, moving)
        XCTAssertEqual(a.frames, 1)
        XCTAssertLessThan(a.captures, 8)
        XCTAssertGreaterThan(b.frames, 12)
    }

    func testListsOnlyMyApps() throws {
        let list = """
        { "com.apple.Maps" = { ApplicationType = System; CFBundleDisplayName = Maps; };
          "com.x.b" = { ApplicationType = User; CFBundleName = Beta; };
          "com.x.a" = { ApplicationType = User; CFBundleDisplayName = Alfa; };
          "com.x.a.UITests.xctrunner" = { ApplicationType = User; CFBundleDisplayName = Runner; }; }
        """
        XCTAssertEqual(try Simctl.parseApps(Data(list.utf8)).map(\.name), ["Alfa", "Beta"])
    }

    func testPushPayload() throws {
        let data = try Push.payload(title: "Hola \"tú\"", body: "¿Qué tal?")
        let aps = (try JSONSerialization.jsonObject(with: data) as? [String: [String: Any]])?["aps"]
        XCTAssertEqual(aps?["alert"] as? [String: String], ["title": "Hola \"tú\"", "body": "¿Qué tal?"])
        XCTAssertThrowsError(try Push.validated(Data("{".utf8)))
        XCTAssertThrowsError(try Push.validated(Data(#"{"alert":"x"}"#.utf8)))
        XCTAssertThrowsError(try Push.payload(title: "", body: String(repeating: "a", count: 5000)))
    }

    func testReadsPixelColors() throws {
        // El recuadro negro está arriba a la izquierda: CoreGraphics cuenta y desde abajo.
        let image = screen(box: CGRect(x: 0, y: 790, width: 10, height: 10))
        XCTAssertEqual(PixelColor(image, x: 9, y: 9)?.hex, "#000000")
        XCTAssertEqual(PixelColor(image, x: 10, y: 9)?.hex, "#FFFFFF")
        XCTAssertNil(PixelColor(image, x: 400, y: 0))
        let color = PixelColor(red: 255, green: 45, blue: 0)
        XCTAssertEqual(color.swiftUI, "Color(red: 1.000, green: 0.176, blue: 0.000)")
        XCTAssertTrue((0...255).allSatisfy { value in
            let text = PixelColor(red: UInt8(value), green: 0, blue: 0).swiftUI.dropFirst(11).prefix(5)
            return Int((Double(text)! * 255).rounded()) == value
        }, "el código copiado da el mismo color")
    }

    func testMeasuresInPoints() {
        let area = CuySimCore.Measurement(from: (147, 99), to: (100, 90), screenWidth: 400, screenHeight: 800)
        XCTAssertEqual([area.x, area.y, area.width, area.height], [100, 90, 48, 10])
        let clipped = CuySimCore.Measurement(from: (-5, 790), to: (9, 900), screenWidth: 400, screenHeight: 800)
        XCTAssertEqual([clipped.x, clipped.y, clipped.width, clipped.height], [0, 790, 10, 10])
        XCTAssertEqual(Points.text(48, scale: 3), "16")
        XCTAssertEqual(Points.text(50, scale: 3), "16.7")
    }

    func testFindsScreenInsideSimulatorWindow() throws {
        // Medido en una ventana real de un iPhone 17 Pro: pantalla en x 24, y 101,5 y 351×763.
        let phone = SimulatorWindow(screen: CGSize(width: 402, height: 874), left: 27, right: 27, top: 18, bottom: 18)
        let rect = try XCTUnwrap(phone.screenRect(in: CGRect(x: 280, y: 33, width: 399, height: 881)))
        XCTAssertEqual(rect.minX, 280 + 24, accuracy: 1)
        XCTAssertEqual(rect.minY, 33 + 101.5, accuracy: 1.5)
        XCTAssertEqual(rect.width, 351, accuracy: 1.5)
        XCTAssertEqual(rect.height, 763, accuracy: 2)
        XCTAssertNil(phone.screenRect(in: CGRect(x: 0, y: 0, width: 881, height: 399)), "en horizontal no se sabe")
    }

    func testTouchMovesAndFades() throws {
        var touch = Touch(.init(time: 1, point: CGPoint(x: 0, y: 0)))
        touch.move(.init(time: 2, point: CGPoint(x: 1, y: 0.5)))
        touch.lift(at: 2)
        XCTAssertNil(touch.state(at: 0.9))
        XCTAssertEqual(try XCTUnwrap(touch.state(at: 1.5)).point, .zero, "durante una pausa no se mueve")
        XCTAssertEqual(try XCTUnwrap(touch.state(at: 1.95)).point.x, 0.5, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(touch.state(at: 2.125)).opacity, 0.5, accuracy: 0.001)
        XCTAssertNil(touch.state(at: 2.3))
        var tap = Touch(.init(time: 1, point: .zero))
        tap.lift(at: 1.01)
        XCTAssertEqual(tap.state(at: 1.14)?.opacity, 1, "un toque corto se ve lo suficiente")
    }

    func testComparison() throws {
        XCTAssertEqual(try Compare.run(screen(), design: screen()).changed, 0)
        // Recuadro de 200×200 en 400×800: 12,5 %. CoreGraphics cuenta desde abajo: y 600-800 es arriba.
        let changed = screen(box: CGRect(x: 0, y: 600, width: 200, height: 200))
        XCTAssertEqual(try Compare.run(changed, design: screen()).changed, 0.125, accuracy: 0.001)
        XCTAssertEqual(try Compare.run(changed, design: screen(), ignoreTop: 0.25).changed, 0, accuracy: 0.001)
        XCTAssertEqual(try Compare.run(screen(), design: screen(200, 400)).changed, 0)
        XCTAssertThrowsError(try Compare.run(screen(), design: screen(800, 400)))
    }
}
