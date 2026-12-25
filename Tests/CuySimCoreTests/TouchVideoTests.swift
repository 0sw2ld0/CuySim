import AVFoundation
import XCTest
@testable import CuySimCore

final class TouchVideoTests: XCTestCase {
    /// Un video blanco con solo dos imágenes, como los que deja simctl con la pantalla quieta.
    static func stillVideo(_ url: URL, shades: [UInt8] = [255, 255]) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 200, AVVideoHeightKey: 400])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for (index, shade) in shades.enumerated() {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 200, 400, kCVPixelFormatType_32BGRA, nil, &buffer)
            let pixels = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            memset(CVPixelBufferGetBaseAddress(pixels), Int32(shade), CVPixelBufferGetDataSize(pixels))
            CVPixelBufferUnlockBaseAddress(pixels, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: 1))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(shades.count), timescale: 1))
        await writer.finishWriting()
    }

    func testDrawsTouchesOnStillVideo() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cuysim-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        try await Self.stillVideo(url)
        var touch = Touch(.init(time: 0.5, point: CGPoint(x: 0.25, y: 0.75)))
        touch.lift(at: 0.8)
        var finish = VideoFinish(screenWidth: 200)
        finish.touches = [touch]
        try await finish.apply(to: url)

        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 2, accuracy: 0.05, "no se pierde el final")
        let rate = try await asset.loadTracks(withMediaType: .video)[0].load(.nominalFrameRate)
        XCTAssertGreaterThan(rate, 50, "el círculo se mueve aunque la pantalla esté quieta")

        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        func color(_ time: Double, _ x: Int, _ y: Int) async throws -> UInt8 {
            let image = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
            return try XCTUnwrap(PixelColor(image, x: x, y: y)).red
        }
        let before = try await color(0.3, 50, 300), during = try await color(0.65, 50, 300)
        let mirrored = try await color(0.65, 50, 100), after = try await color(1.5, 50, 300)
        XCTAssertGreaterThan(before, 240)
        XCTAssertLessThan(during, 200, "abajo a la izquierda, donde se tocó")
        XCTAssertGreaterThan(mirrored, 240, "no sale invertido en vertical")
        XCTAssertGreaterThan(after, 240)
    }
}
