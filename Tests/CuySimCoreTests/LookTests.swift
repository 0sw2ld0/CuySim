import AVFoundation
import CoreGraphics
import XCTest
@testable import CuySimCore

final class LookTests: XCTestCase {
    private func plain(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ size: CGSize = CGSize(width: 40, height: 80)) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                              space: Frame.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(Frame.color(r, g, b)); context.fill(CGRect(origin: .zero, size: size))
        return try XCTUnwrap(context.makeImage())
    }

    private func color(_ look: Look, _ r: CGFloat, _ g: CGFloat, _ b: CGFloat) throws -> [Int] {
        let pixel = try XCTUnwrap(PixelColor(look.apply(plain(r, g, b)), x: 20, y: 40))
        return [Int(pixel.red), Int(pixel.green), Int(pixel.blue)]
    }

    private func close(_ a: [Int], _ b: [Int], _ message: String = "", line: UInt = #line) {
        for (x, y) in zip(a, b) { XCTAssertEqual(Double(x), Double(y), accuracy: 2, "\(message) \(a) \(b)", line: line) }
    }

    func testColors() throws {
        try close(color(Look(inverted: true), 1, 0, 0.5), [0, 255, 127], "se invierte el valor, no la luz")
        for vision in Vision.allCases {
            try close(color(Look(vision: vision), 1, 1, 1), [255, 255, 255], "\(vision): el blanco no cambia")
            try close(color(Look(vision: vision), 0, 0, 0), [0, 0, 0], "\(vision): el negro no cambia")
        }
        // Calculados aparte con las matrices de Machado (2009) en luz lineal.
        try close(color(Look(vision: .deuteranopia), 1, 0, 0), [163, 144, 0])
        try close(color(Look(vision: .protanopia), 0, 1, 0), [255, 229, 0])
        let gray = try color(Look(vision: .achromatopsia), 1, 0, 0)
        XCTAssertEqual(Set(gray).count, 1)
        close(gray, [127, 127, 127])
    }

    func testStoreSizes() throws {
        let shot = try plain(0, 0, 1, CGSize(width: 402, height: 874)), wide = try plain(0, 0, 1, CGSize(width: 874, height: 402))
        for size in StoreSize.allCases {
            for (image, landscape) in [(shot, false), (wide, true)] {
                for result in [try Frame.render(image, background: .transparent, size: size), try Frame.fit(image, size: size, background: .black)] {
                    XCTAssertEqual(result.width, Int(landscape ? size.portrait.height : size.portrait.width))
                    XCTAssertEqual(result.height, Int(landscape ? size.portrait.width : size.portrait.height))
                    XCTAssertEqual(result.alphaInfo, .noneSkipLast, "App Store no admite transparencia")
                }
            }
        }
        let full = try Frame.fit(shot, size: .iPhoneLarge, background: .white)
        XCTAssertEqual(PixelColor(full, x: 0, y: 0)?.hex, "#0000FF", "llena la imagen aunque las proporciones varíen un poco")
        XCTAssertEqual(PixelColor(try Frame.fit(shot, size: .iPad, background: .white), x: 0, y: 0)?.hex, "#FFFFFF", "en un iPad sobra a los lados")
        XCTAssertEqual(PixelColor(try Frame.render(shot, background: .transparent, size: .iPhone), x: 0, y: 0)?.hex, "#FFFFFF")
    }

    private func finish(_ change: (inout VideoFinish) -> Void) async throws -> (size: CGSize, rate: Float, sounds: Int, duration: Double, image: CGImage) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cuysim-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        try await TouchVideoTests.stillVideo(url)
        var finish = VideoFinish(screenWidth: 200)
        change(&finish)
        XCTAssertFalse(finish.changesNothing)
        try await finish.apply(to: url)
        let asset = AVURLAsset(url: url), track = try await asset.loadTracks(withMediaType: .video)[0]
        let image = try await AVAssetImageGenerator(asset: asset).image(at: CMTime(value: 1, timescale: 2)).image
        return try await (track.load(.naturalSize), track.load(.nominalFrameRate), asset.loadTracks(withMediaType: .audio).count,
                          asset.load(.duration).seconds, image)
    }

    func testFramedVideo() async throws {
        let shape = try plain(1, 1, 1, CGSize(width: 200, height: 400))
        let video = try await finish { $0.frame = .black; $0.shape = shape }
        let layout = FrameLayout(screen: CGSize(width: 200, height: 400), radius: 0, background: .black).fitting(VideoFinish.longest)
        XCTAssertEqual(video.size, layout.canvas)
        XCTAssertEqual(Int(video.size.width) % 2, 0)
        XCTAssertLessThan(try XCTUnwrap(PixelColor(video.image, x: 3, y: 3)).red, 20, "el fondo")
        XCTAssertGreaterThan(try XCTUnwrap(PixelColor(video.image, x: Int(video.size.width / 2), y: Int(video.size.height / 2))).red, 235, "la pantalla")
        XCTAssertEqual(video.duration, 2, accuracy: 0.05)
    }

    func testStoreVideo() async throws {
        let video = try await finish { $0.size = .iPhone; $0.orientation = .left }
        XCTAssertEqual(video.size, CGSize(width: 1920, height: 886), "en horizontal, como el teléfono")
        XCTAssertEqual(video.rate, 30, accuracy: 0.5)
        XCTAssertEqual(video.sounds, 1)
        XCTAssertEqual(video.duration, 2, accuracy: 0.05)
    }

    func testTurnedVideoKeepsItsSize() async throws {
        let video = try await finish { $0.orientation = .right; $0.look = Look(inverted: true) }
        XCTAssertEqual(video.size, CGSize(width: 400, height: 200))
        XCTAssertLessThan(try XCTUnwrap(PixelColor(video.image, x: 200, y: 100)).red, 20, "el blanco sale negro")
        XCTAssertEqual(video.sounds, 0)
        XCTAssertTrue(VideoFinish(screenWidth: 200).changesNothing)
    }
}
