import AVFoundation
import CoreGraphics
import CoreImage

/// Un dedo desde que toca la pantalla hasta que se levanta.
public struct Touch: Sendable, Equatable {
    public struct Sample: Sendable, Equatable {
        /// Segundos desde el inicio del video.
        public let time: TimeInterval
        /// De 0 a 1, desde arriba a la izquierda.
        public let point: CGPoint
        public init(time: TimeInterval, point: CGPoint) { self.time = time; self.point = point }
    }
    public private(set) var samples: [Sample]
    public private(set) var end: TimeInterval?

    public init(_ first: Sample) { samples = [first] }
    public mutating func move(_ sample: Sample) { samples.append(sample) }
    public mutating func lift(at time: TimeInterval) { end = time }

    public func shifted(by seconds: TimeInterval) -> Touch {
        var copy = self
        copy.samples = samples.map { Sample(time: $0.time + seconds, point: $0.point) }
        copy.end = end.map { $0 + seconds }
        return copy
    }

    static let fade = 0.25
    /// Un toque muy corto se mantiene lo justo para que se vea.
    static let shortest = 0.15

    /// Posición e intensidad en un momento del video, o nil si no se ve.
    func state(at time: TimeInterval) -> (point: CGPoint, opacity: Double)? {
        guard let first = samples.first, time >= first.time else { return nil }
        var opacity = 1.0
        if let end {
            opacity = 1 - (time - max(end, first.time + Self.shortest)) / Self.fade
            guard opacity > 0 else { return nil }
        }
        guard let next = samples.firstIndex(where: { $0.time > time }) else {
            return (samples[samples.count - 1].point, min(opacity, 1))
        }
        // Entre dos posiciones se avanza en línea recta; si hubo una pausa, solo al final de ella.
        let a = samples[next - 1], b = samples[next]
        let travel = min(b.time - a.time, 0.1)
        let part = max(0, (time - (b.time - travel)) / travel)
        return (CGPoint(x: a.point.x + (b.point.x - a.point.x) * part, y: a.point.y + (b.point.y - a.point.y) * part),
                min(opacity, 1))
    }
}

public enum TouchVideo {
    /// Dibuja los toques sobre el video y lo reemplaza. Si algo falla, el original queda intacto.
    /// - screenWidth: ancho de la pantalla en puntos, para que el círculo tenga el tamaño de un dedo.
    public static func draw(_ touches: [Touch], on url: URL, screenWidth: CGFloat) async throws {
        guard !touches.isEmpty else { return }
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw SimctlError(L("El video no tiene imagen.", "The video has no picture."))
        }
        let size = try await track.load(.naturalSize)
        let diameter = (size.width / screenWidth * 44).rounded()
        let dot = CIImage(cgImage: try circle(diameter))

        let composition = try await AVMutableVideoComposition.videoComposition(with: asset) { request in
            var image = request.sourceImage
            for touch in touches {
                guard let state = touch.state(at: request.compositionTime.seconds) else { continue }
                // Core Image cuenta desde abajo.
                let x = state.point.x * size.width - diameter / 2
                let y = (1 - state.point.y) * size.height - diameter / 2
                image = dot
                    .applyingFilter("CIColorMatrix", parameters: [
                        "inputRVector": CIVector(x: state.opacity, y: 0, z: 0, w: 0),
                        "inputGVector": CIVector(x: 0, y: state.opacity, z: 0, w: 0),
                        "inputBVector": CIVector(x: 0, y: 0, z: state.opacity, w: 0),
                        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: state.opacity)])
                    .transformed(by: CGAffineTransform(translationX: x, y: y))
                    .composited(over: image)
            }
            request.finish(with: image.cropped(to: request.sourceImage.extent), context: nil)
        }
        // simctl solo guarda imágenes cuando algo cambia; el círculo necesita un ritmo constante.
        // Sin quitar la pista de referencia, frameDuration no se tiene en cuenta.
        composition.sourceTrackIDForFrameTiming = kCMPersistentTrackID_Invalid
        composition.frameDuration = CMTime(value: 1, timescale: 60)

        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw SimctlError(L("No se pudo preparar el video.", "The video could not be prepared."))
        }
        let output = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: output) }
        export.videoComposition = composition
        export.outputURL = output
        export.outputFileType = .mp4
        await export.export()
        guard export.status == .completed else {
            throw export.error ?? SimctlError(L("No se pudieron dibujar los toques.", "The touches could not be drawn."))
        }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: output)
    }

    /// Gris translúcido con borde blanco: se distingue sobre fondos claros y oscuros.
    private static func circle(_ diameter: CGFloat) throws -> CGImage {
        guard let context = CGContext(
            data: nil, width: Int(diameter), height: Int(diameter), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw SimctlError(L("No se pudieron dibujar los toques.", "The touches could not be drawn."))
        }
        let line = diameter * 0.06
        let shape = CGRect(x: 0, y: 0, width: diameter, height: diameter).insetBy(dx: line, dy: line)
        context.setFillColor(CGColor(srgbRed: 0.25, green: 0.25, blue: 0.28, alpha: 0.45))
        context.fillEllipse(in: shape)
        context.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.95))
        context.setLineWidth(line)
        context.strokeEllipse(in: shape)
        return context.makeImage()!
    }
}
