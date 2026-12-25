import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// El tramo elegido de un video, en segundos. Siempre dura al menos una décima.
public struct Clip: Equatable, Sendable {
    public let duration: Double
    public private(set) var start = 0.0
    public private(set) var end: Double
    public var length: Double { end - start }
    private var gap: Double { min(0.1, duration) }

    public init(duration: Double) {
        self.duration = duration
        end = duration
    }

    /// Al arrastrar un extremo, el otro se aparta si hace falta.
    public mutating func dragStart(to value: Double) {
        start = min(max(value, 0), duration - gap)
        end = max(end, start + gap)
    }

    public mutating func dragEnd(to value: Double) {
        end = max(min(value, duration), gap)
        start = min(start, end - gap)
    }

    /// Al escribir, el otro extremo no se mueve: al teclear «12», el «1» no debe arrastrarlo.
    public mutating func typeStart(_ value: Double) { start = min(max(value, 0), end - gap) }
    public mutating func typeEnd(_ value: Double) { end = max(min(value, duration), start + gap) }
}

/// Recorta un video o lo convierte en GIF. Siempre crea un archivo nuevo: el original no se toca.
public enum VideoEdit {
    public static func duration(_ url: URL) async throws -> Double {
        let asset = AVURLAsset(url: url)
        guard let seconds = try? await asset.load(.duration).seconds, seconds.isFinite, seconds > 0,
              try await !asset.loadTracks(withMediaType: .video).isEmpty else {
            throw SimctlError(L("El archivo no es un video que se pueda leer.", "The file isn’t a readable video."))
        }
        return seconds
    }

    /// Ajusta el tramo a la duración del video, o explica por qué no vale.
    static func range(from start: Double?, to end: Double?, duration: Double) throws -> ClosedRange<Double> {
        let start = max(start ?? 0, 0), end = min(end ?? duration, duration)
        guard start.isFinite, end.isFinite, end - start >= 0.1 else {
            throw SimctlError(L("El final debe ir después del inicio, y los dos dentro del video.",
                                "The end must come after the start, and both must be inside the video."))
        }
        return start...end
    }

    public static func trim(_ url: URL, from start: Double? = nil, to end: Double? = nil, output: URL) async throws {
        let range = try await range(from: start, to: end, duration: duration(url))
        try different(url, output)
        let asset = AVURLAsset(url: url)
        let composition = try await AVMutableVideoComposition.videoComposition(withPropertiesOf: asset)
        try await export(asset, composition, range: range, to: output)
    }

    /// - width: ancho máximo en píxeles; el video nunca se agranda.
    /// - progress: de 0 a 1.
    public static func gif(_ url: URL, from start: Double? = nil, to end: Double? = nil, fps: Double = 15, width: Int = 480,
                           output: URL, progress: (@Sendable (Double) -> Void)? = nil) async throws {
        let range = try await range(from: start, to: end, duration: duration(url))
        try different(url, output)
        // Por debajo de 2 centésimas, los navegadores frenan el GIF a 10 imágenes por segundo.
        guard (1...50).contains(fps) else { throw SimctlError(L("Un GIF admite de 1 a 50 imágenes por segundo.", "A GIF allows 1 to 50 frames per second.")) }
        guard width >= 16 else { throw SimctlError(L("El ancho mínimo es de 16 píxeles.", "The minimum width is 16 pixels.")) }

        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: width, height: 0)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        let temporary = output.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).gif")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let failed = SimctlError(L("No se pudo crear el GIF.", "The GIF could not be created."))
        guard let file = CGImageDestinationCreateWithURL(temporary as CFURL, UTType.gif.identifier as CFString, 0, nil) else { throw failed }
        CGImageDestinationSetProperties(file, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)

        let ends = frameEnds(length: range.upperBound - range.lowerBound, fps: fps)
        var pending: (image: CGImage, pixels: Data, centiseconds: Int)?
        func write() {
            guard let pending else { return }
            let delay = Double(pending.centiseconds) / 100
            CGImageDestinationAddImage(file, pending.image, [kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: delay, kCGImagePropertyGIFUnclampedDelayTime: delay]] as CFDictionary)
        }
        for (index, end) in ends.enumerated() {
            try Task.checkCancellation()
            let length = end - (index == 0 ? 0 : ends[index - 1])
            let time = CMTime(seconds: range.lowerBound + Double(index) / fps, preferredTimescale: 60_000)
            let (image, pixels) = try flat(await generator.image(at: time).image)
            // Con la pantalla quieta se alarga la imagen anterior: pesa mucho menos.
            if let last = pending, last.pixels == pixels, last.centiseconds + length <= 6000 {
                pending?.centiseconds += length
            } else {
                write()
                pending = (image, pixels, length)
            }
            progress?(Double(index + 1) / Double(ends.count))
        }
        write()
        guard CGImageDestinationFinalize(file) else { throw failed }
        try replace(output, with: temporary)
    }

    /// Dónde acaba cada imagen, en centésimas: el GIF no mide más fino. Se redondea el total y no
    /// cada pausa, para que la duración no se vaya sumando errores.
    static func frameEnds(length: Double, fps: Double) -> [Int] {
        let count = max(1, Int((length * fps).rounded()))
        return (1...count).map { Int((Double($0) / fps * 100).rounded()) }
    }

    /// Copia en sRGB, sin transparencia, junto a sus píxeles para comparar.
    private static func flat(_ image: CGImage) throws -> (CGImage, Data) {
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw SimctlError(L("No se pudo leer el video.", "The video could not be read."))
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let copy = context.makeImage(), let pixels = context.data else {
            throw SimctlError(L("No se pudo leer el video.", "The video could not be read."))
        }
        return (copy, Data(bytes: pixels, count: image.width * 4 * image.height))
    }

    /// Exporta con imágenes a ritmo fijo. simctl solo guarda imágenes cuando algo cambia, así que
    /// un tramo quieto podría no tener ninguna.
    static func export(_ asset: AVAsset, _ composition: AVMutableVideoComposition, range: ClosedRange<Double>? = nil,
                       fps: Int32 = 60, to output: URL) async throws {
        // Sin quitar la pista de referencia, frameDuration no se tiene en cuenta.
        composition.sourceTrackIDForFrameTiming = kCMPersistentTrackID_Invalid
        composition.frameDuration = CMTime(value: 1, timescale: fps)
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw SimctlError(L("No se pudo preparar el video.", "The video could not be prepared."))
        }
        let temporary = output.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: temporary) }
        export.videoComposition = composition
        export.outputURL = temporary
        export.outputFileType = .mp4
        if let range {
            export.timeRange = CMTimeRange(start: CMTime(seconds: range.lowerBound, preferredTimescale: 60_000),
                                           end: CMTime(seconds: range.upperBound, preferredTimescale: 60_000))
        }
        await export.export()
        guard export.status == .completed else {
            throw export.error ?? SimctlError(L("No se pudo guardar el video.", "The video could not be saved."))
        }
        try replace(output, with: temporary)
    }

    private static func different(_ original: URL, _ output: URL) throws {
        guard original.resolvingSymlinksInPath().path.lowercased() != output.resolvingSymlinksInPath().path.lowercased() else {
            throw SimctlError(L("Elige otro nombre: el video original no se sustituye.", "Choose another name: the original video isn’t replaced."))
        }
    }

    private static func replace(_ output: URL, with temporary: URL) throws {
        if FileManager.default.fileExists(atPath: output.path) {
            _ = try FileManager.default.replaceItemAt(output, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: output)
        }
    }
}
