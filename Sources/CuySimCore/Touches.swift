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

/// Lo que se hace con una grabación al terminar, todo en una sola pasada.
public struct VideoFinish: Sendable {
    public var touches: [Touch] = []
    /// Ancho de la pantalla derecha en puntos, para que cada círculo tenga el tamaño de un dedo.
    public var screenWidth: CGFloat
    /// Cómo estaba el teléfono al empezar: simctl siempre graba en vertical.
    public var orientation = ScreenOrientation.portrait
    public var look = Look()
    /// Con marco, sobre este fondo. Un MP4 no admite transparencia: en su lugar va blanco.
    public var frame: FrameBackground?
    /// Medidas, 30 imágenes por segundo y pista de sonido, como pide App Store Connect.
    public var size: StoreSize?
    /// La pantalla con las esquinas transparentes, para recortarlas en el marco.
    public var shape: CGImage?

    public init(screenWidth: CGFloat) { self.screenWidth = screenWidth }

    public var changesNothing: Bool {
        touches.isEmpty && orientation == .portrait && look.isNormal && frame == nil && size == nil
    }

    /// Un video más grande no se ve mejor al compartirlo y pesa mucho más.
    static let longest: CGFloat = 1920

    /// Reemplaza el video. Si algo falla, el original queda intacto.
    public func apply(to url: URL) async throws {
        guard !changesNothing else { return }
        var asset: AVAsset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw SimctlError(L("El video no tiene imagen.", "The video has no picture."))
        }
        let native = try await track.load(.naturalSize), screen = orientation.size(native)
        let turn = orientation.transform(native)
        let diameter = (screen.width / screenWidth * 44).rounded()
        let dot = CIImage(cgImage: try Self.circle(diameter))

        // Dónde va la pantalla, qué hay detrás y qué forma tiene. Sin marco ni medidas, no cambia de tamaño.
        var layout: FrameLayout?, back: CIImage?, mask: CIImage?
        if frame != nil || size != nil {
            let canvas = size?.pixels(like: screen, video: true)
            let place: FrameLayout
            if let frame {
                let radius = try shape.map { try Frame.screenRadius($0) * screen.width / CGFloat($0.width) } ?? 0
                // El margen de un fondo que no puede ser transparente es el mismo que el de los demás.
                place = FrameLayout(screen: screen, radius: radius, background: frame == .transparent ? .white : frame, canvas: canvas).fitting(Self.longest)
            } else {
                place = FrameLayout(filling: canvas!, with: screen)
            }
            layout = place
            back = CIImage(cgImage: try place.draw(frame ?? .black, opaque: true, bezel: frame != nil))
            if frame != nil, let shape {
                mask = CIImage(cgImage: shape).transformed(by: Self.fit(CGSize(width: shape.width, height: shape.height), in: place.screen))
            }
        }
        let silence = FileManager.default.temporaryDirectory.appendingPathComponent("cuysim-\(UUID().uuidString).caf")
        // Se lee durante toda la exportación.
        defer { try? FileManager.default.removeItem(at: silence) }
        if size != nil { asset = try await Self.adding(silence, to: asset) }

        let (touches, look, output) = (touches, look, layout?.canvas ?? screen)
        let settled = (layout, back, mask)
        let composition = try await AVMutableVideoComposition.videoComposition(with: asset) { request in
            var image = request.sourceImage.transformed(by: turn)
            for touch in touches {
                guard let state = touch.state(at: request.compositionTime.seconds) else { continue }
                // Core Image cuenta desde abajo.
                let x = state.point.x * screen.width - diameter / 2
                let y = (1 - state.point.y) * screen.height - diameter / 2
                image = dot
                    .applyingFilter("CIColorMatrix", parameters: [
                        "inputRVector": CIVector(x: state.opacity, y: 0, z: 0, w: 0),
                        "inputGVector": CIVector(x: 0, y: state.opacity, z: 0, w: 0),
                        "inputBVector": CIVector(x: 0, y: 0, z: state.opacity, w: 0),
                        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: state.opacity)])
                    .transformed(by: CGAffineTransform(translationX: x, y: y))
                    .composited(over: image)
            }
            image = look.apply(image.cropped(to: CGRect(origin: .zero, size: screen)))
            if let layout = settled.0, let back = settled.1 {
                image = image.transformed(by: Self.fit(screen, in: layout.screen), highQualityDownsample: true).cropped(to: layout.screen)
                if let mask = settled.2 {
                    image = image.applyingFilter("CIBlendWithAlphaMask", parameters: [
                        kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: mask])
                }
                image = image.composited(over: back)
            }
            request.finish(with: image.cropped(to: CGRect(origin: .zero, size: output)), context: nil)
        }
        composition.renderSize = output
        try await VideoEdit.export(asset, composition, fps: size == nil ? 60 : 30, to: url)
    }

    private static func fit(_ size: CGSize, in rect: CGRect) -> CGAffineTransform {
        CGAffineTransform(a: rect.width / size.width, b: 0, c: 0, d: rect.height / size.height, tx: rect.minX, ty: rect.minY)
    }

    /// App Store Connect pide una pista de sonido estéreo, aunque no suene nada.
    private static func adding(_ file: URL, to asset: AVAsset) async throws -> AVAsset {
        let failed = SimctlError(L("No se pudo preparar el sonido del video.", "The video’s sound could not be prepared."))
        let duration = try await asset.load(.duration)
        guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48_000, channels: 2, interleaved: true),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000) else { throw failed }
        buffer.frameLength = 48_000
        try AVAudioFile(forWriting: file, settings: format.settings, commonFormat: .pcmFormatInt16, interleaved: true).write(from: buffer)
        let second = AVURLAsset(url: file), whole = AVMutableComposition()
        guard let silence = try await second.loadTracks(withMediaType: .audio).first,
              let picture = try await asset.loadTracks(withMediaType: .video).first,
              let sound = whole.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid),
              let video = whole.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw failed }
        try video.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: picture, at: .zero)
        var time = CMTime.zero
        while time < duration {
            let length = min(CMTime(value: 1, timescale: 1), duration - time)
            try sound.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: silence, at: time)
            time = time + length
        }
        return whole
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
