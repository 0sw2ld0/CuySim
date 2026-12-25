import AVFoundation
import XCTest
@testable import CuySimCore

final class VideoEditTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")
    private var video: URL { folder.appendingPathComponent("original.mp4") }

    /// Un segundo negro, uno gris y dos blancos, con una sola imagen por segundo.
    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("cuysim-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await TouchVideoTests.stillVideo(video, shades: [0, 128, 255, 255])
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func shade(_ url: URL, at time: Double) async throws -> Int {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
        return Int(try XCTUnwrap(PixelColor(image, x: 100, y: 200)).red)
    }

    func testTrimsAndKeepsTheOriginal() async throws {
        let before = try Data(contentsOf: video)
        let output = folder.appendingPathComponent("corto.mp4")
        try await VideoEdit.trim(video, from: 1.5, to: 2.5, output: output)
        let duration = try await VideoEdit.duration(output)
        XCTAssertEqual(duration, 1, accuracy: 0.05)
        let first = try await shade(output, at: 0.1), last = try await shade(output, at: 0.8)
        XCTAssertEqual(first, 128, accuracy: 12, "empieza con la imagen que ya estaba en pantalla")
        XCTAssertGreaterThan(last, 240)
        XCTAssertEqual(try Data(contentsOf: video), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 2, "sin archivos a medias")
    }

    func testTrimsAStretchWithoutFrames() async throws {
        let output = folder.appendingPathComponent("quieto.mp4")
        try await VideoEdit.trim(video, from: 0.2, to: 0.8, output: output)
        let color = try await shade(output, at: 0.3), duration = try await VideoEdit.duration(output)
        XCTAssertLessThan(color, 12)
        XCTAssertEqual(duration, 0.6, accuracy: 0.05)
    }

    func testGIFMergesStillFrames() async throws {
        let output = folder.appendingPathComponent("corto.gif")
        try await VideoEdit.gif(video, from: 0.5, to: 3.5, fps: 10, width: 100, output: output)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(output as CFURL, nil))
        let count = CGImageSourceGetCount(source)
        XCTAssertLessThan(count, 10, "30 imágenes, casi todas repetidas")
        var total = 0.0
        for index in 0..<count {
            let info = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = info?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            total += try XCTUnwrap(gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
        }
        XCTAssertEqual(total, 3, accuracy: 0.02)
        let first = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let last = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, count - 1, nil))
        XCTAssertEqual([first.width, first.height], [100, 200])
        XCTAssertLessThan(try XCTUnwrap(PixelColor(first, x: 50, y: 100)).red, 12)
        XCTAssertGreaterThan(try XCTUnwrap(PixelColor(last, x: 50, y: 100)).red, 240)
    }

    func testGIFShowsTouches() async throws {
        var touch = Touch(.init(time: 0, point: CGPoint(x: 0.5, y: 0.5)))
        touch.lift(at: 2)
        let copy = folder.appendingPathComponent("toques.mp4"), output = folder.appendingPathComponent("toques.gif")
        try await TouchVideoTests.stillVideo(copy)
        var finish = VideoFinish(screenWidth: 200)
        finish.touches = [touch]
        try await finish.apply(to: copy)
        try await VideoEdit.gif(copy, from: 0.5, to: 1.5, fps: 10, width: 200, output: output)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(output as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertLessThan(try XCTUnwrap(PixelColor(image, x: 100, y: 200)).red, 200)
    }

    func testRejectsBadRangesAndTheOriginalAsOutput() async throws {
        XCTAssertEqual(try VideoEdit.range(from: nil, to: 99, duration: 4), 0...4)
        XCTAssertThrowsError(try VideoEdit.range(from: 3, to: 2, duration: 4))
        XCTAssertThrowsError(try VideoEdit.range(from: 5, to: nil, duration: 4))
        for output in [video, folder.appendingPathComponent("ORIGINAL.mp4")] {
            do {
                try await VideoEdit.trim(video, from: 0, to: 1, output: output)
                XCTFail("no debe sustituir el original")
            } catch {}
        }
    }

    func testClipEdges() {
        var clip = Clip(duration: 20)
        XCTAssertEqual(clip.length, 20)
        clip.dragStart(to: 12)
        clip.dragEnd(to: 5)
        XCTAssertEqual(clip.end, 5)
        XCTAssertEqual(clip.start, 4.9, accuracy: 0.001, "al arrastrar, el inicio se aparta")
        clip.dragStart(to: 99)
        XCTAssertEqual(clip.end, 20)
        XCTAssertEqual(clip.start, 19.9, accuracy: 0.001)

        clip.typeStart(5)
        clip.typeEnd(1)
        clip.typeEnd(12)
        XCTAssertEqual(clip.start, 5, "teclear «12» no mueve el inicio")
        XCTAssertEqual(clip.end, 12)
        clip.typeStart(-3)
        clip.typeEnd(500)
        XCTAssertEqual([clip.start, clip.end], [0, 20])

        var short = Clip(duration: 0.05)
        short.dragStart(to: 1)
        XCTAssertEqual([short.start, short.end], [0, 0.05], "un video mínimo no se rompe")
    }

    func testGIFTimingDoesNotDrift() {
        let ends = VideoEdit.frameEnds(length: 10, fps: 15)
        XCTAssertEqual(ends.count, 150)
        XCTAssertEqual(ends.last, 1000)
        XCTAssertEqual(Array(ends.prefix(3)), [7, 13, 20])
    }
}
