import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageFile {
    /// - immediately: descomprime ya, y no la primera vez que se dibuja.
    public static func decode(_ data: Data, immediately: Bool = false) throws -> CGImage {
        let options = [kCGImageSourceShouldCacheImmediately: immediately] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, options) else {
            throw SimctlError(L("No se pudo leer la imagen.", "The image could not be read."))
        }
        return image
    }

    public static func png(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, UTType.png.identifier as CFString, 1, nil) else {
            throw SimctlError(L("No se pudo crear el PNG.", "The PNG could not be created."))
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw SimctlError(L("No se pudo crear el PNG.", "The PNG could not be created."))
        }
        return data as Data
    }
}

/// RGBA de 8 bits en sRGB, con la fila 0 arriba.
struct Pixels {
    let width: Int
    let height: Int
    var bytes: [UInt8]

    init(_ image: CGImage, width: Int? = nil, height: Int? = nil) throws {
        let w = width ?? image.width, h = height ?? image.height
        self.width = w
        self.height = h
        bytes = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { throw SimctlError(L("No se pudo procesar la imagen.", "The image could not be processed.")) }
    }
}

public enum FrameBackground: String, CaseIterable, Sendable {
    case transparent, white, black, gradient
}

public enum Frame {
    /// Radio de la pantalla, deducido de sus esquinas transparentes. En un círculo, la
    /// diagonal entra en la pantalla a 0,293 veces el radio.
    static func screenRadius(_ image: CGImage) throws -> CGFloat {
        let pixels = try Pixels(image)
        let limit = min(pixels.width, pixels.height) / 4
        for i in 0..<limit where pixels.bytes[(i * pixels.width + i) * 4 + 3] > 127 {
            return CGFloat(i) / 0.2929
        }
        return 0
    }

    static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    static func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(colorSpace: space, components: [r, g, b, a])!
    }

    /// Dibuja un marco propio alrededor de la captura; no usa imágenes de Apple.
    /// - size: si se indica, la imagen mide eso y no tiene transparencia, como pide App Store Connect.
    public static func render(_ shot: CGImage, background: FrameBackground, size: StoreSize? = nil) throws -> CGImage {
        let screen = CGSize(width: shot.width, height: shot.height)
        let layout = FrameLayout(screen: screen, radius: try screenRadius(shot), background: background, canvas: size?.pixels(like: screen))
        return try layout.draw(background, opaque: size != nil) { $0.draw(shot, in: layout.screen) }
    }

    /// Sin marco y con las medidas de App Store. Si las proporciones no coinciden, el fondo rellena lo que falta.
    public static func fit(_ shot: CGImage, size: StoreSize, background: FrameBackground) throws -> CGImage {
        let screen = CGSize(width: shot.width, height: shot.height), canvas = size.pixels(like: screen)
        let layout = FrameLayout(filling: canvas, with: screen)
        return try layout.draw(background, opaque: true, bezel: false) {
            $0.interpolationQuality = .high
            $0.draw(shot, in: layout.screen)
        }
    }
}

/// Dónde va cada cosa en una imagen o un video con marco, en píxeles y con el origen abajo a la izquierda.
struct FrameLayout: Equatable, Sendable {
    let canvas: CGSize
    let screen: CGRect
    /// Radio de las esquinas de la pantalla.
    let radius: CGFloat
    let bezel, edge: CGFloat
    /// Lado corto de la pantalla, con el que se miden las sombras.
    private var short: CGFloat { min(screen.width, screen.height) }

    /// - canvas: lo que debe medir todo; sin él, la pantalla conserva su tamaño y el fondo se añade alrededor.
    init(screen: CGSize, radius: CGFloat, background: FrameBackground, canvas: CGSize? = nil) {
        let short = min(screen.width, screen.height)
        let bezel = (short * 0.032).rounded(), edge = (short * 0.008).rounded()
        guard let canvas else {
            let inset = bezel + edge + (background == .transparent ? 0 : (short * 0.14).rounded())
            self.init(canvas: CGSize(width: screen.width + inset * 2, height: screen.height + inset * 2),
                      screen: CGRect(x: inset, y: inset, width: screen.width, height: screen.height),
                      radius: radius, bezel: bezel, edge: edge)
            return
        }
        let body = CGSize(width: screen.width + (bezel + edge) * 2, height: screen.height + (bezel + edge) * 2)
        let margin = min(canvas.width, canvas.height) * 0.08
        let scale = min((canvas.width - margin * 2) / body.width, (canvas.height - margin * 2) / body.height)
        let size = CGSize(width: (screen.width * scale).rounded(), height: (screen.height * scale).rounded())
        self.init(canvas: canvas,
                  screen: CGRect(x: ((canvas.width - size.width) / 2).rounded(), y: ((canvas.height - size.height) / 2).rounded(),
                                 width: size.width, height: size.height),
                  radius: radius * scale, bezel: (bezel * scale).rounded(), edge: (edge * scale).rounded())
    }

    /// La pantalla sola, tan grande como quepa. Una diferencia mínima de proporciones se estira y no se nota.
    init(filling canvas: CGSize, with screen: CGSize) {
        let (x, y) = (canvas.width / screen.width, canvas.height / screen.height)
        var size = canvas
        if abs(x / y - 1) > 0.015 {
            let scale = min(x, y)
            size = CGSize(width: (screen.width * scale).rounded(), height: (screen.height * scale).rounded())
        }
        self.init(canvas: canvas, screen: CGRect(x: ((canvas.width - size.width) / 2).rounded(), y: ((canvas.height - size.height) / 2).rounded(),
                                                 width: size.width, height: size.height), radius: 0, bezel: 0, edge: 0)
    }

    private init(canvas: CGSize, screen: CGRect, radius: CGFloat, bezel: CGFloat, edge: CGFloat) {
        self.canvas = canvas
        self.screen = screen
        self.radius = radius
        self.bezel = bezel
        self.edge = edge
    }

    /// Lo mismo más pequeño y con medidas pares, como pide el video.
    func fitting(_ longest: CGFloat) -> FrameLayout {
        let scale = min(longest / max(canvas.width, canvas.height), 1)
        func even(_ value: CGFloat) -> CGFloat { (value * scale / 2).rounded() * 2 }
        return FrameLayout(canvas: CGSize(width: even(canvas.width), height: even(canvas.height)),
                           screen: CGRect(x: (screen.minX * scale).rounded(), y: (screen.minY * scale).rounded(),
                                          width: (screen.width * scale).rounded(), height: (screen.height * scale).rounded()),
                           radius: radius * scale, bezel: bezel * scale, edge: edge * scale)
    }

    /// El fondo y el marco. `content` dibuja la pantalla encima.
    func draw(_ background: FrameBackground, opaque: Bool, bezel drawsBezel: Bool = true,
              content: (CGContext) -> Void = { _ in }) throws -> CGImage {
        let failed = SimctlError(L("No se pudo dibujar el marco.", "The frame could not be drawn."))
        guard let context = CGContext(
            data: nil, width: Int(canvas.width), height: Int(canvas.height), bitsPerComponent: 8, bytesPerRow: 0, space: Frame.space,
            bitmapInfo: (opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue) else { throw failed }
        let all = CGRect(origin: .zero, size: canvas)
        switch background {
        case .transparent where !opaque: break
        // Donde no cabe la transparencia, blanco.
        case .white, .transparent: context.setFillColor(Frame.color(1, 1, 1)); context.fill(all)
        case .black: context.setFillColor(Frame.color(0, 0, 0)); context.fill(all)
        case .gradient:
            let gradient = CGGradient(colorsSpace: Frame.space, colors: [
                Frame.color(0.98, 0.72, 0.35), Frame.color(0.85, 0.35, 0.33),
            ] as CFArray, locations: [0, 1])!
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: canvas.height), end: CGPoint(x: canvas.width, y: 0), options: [])
        }
        if drawsBezel {
            func fill(_ rect: CGRect, radius: CGFloat, _ fillColor: CGColor) {
                context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
                context.setFillColor(fillColor)
                context.fillPath()
            }
            let base = max(radius, short * 0.03)
            context.saveGState()
            if background != .transparent || opaque {
                context.setShadow(offset: CGSize(width: 0, height: -short * 0.02), blur: short * 0.06, color: Frame.color(0, 0, 0, 0.35))
            }
            fill(screen.insetBy(dx: -bezel - edge, dy: -bezel - edge), radius: base + bezel + edge, Frame.color(0.36, 0.36, 0.38))
            context.restoreGState()
            fill(screen.insetBy(dx: -bezel, dy: -bezel), radius: base + bezel, Frame.color(0.02, 0.02, 0.02))
        }
        content(context)
        guard let image = context.makeImage() else { throw failed }
        return image
    }
}

/// Medidas que acepta App Store Connect. Las que piden para publicar son la de iPhone y, si la app es para iPad, la de iPad.
public enum StoreSize: String, CaseIterable, Sendable {
    case iPhone = "iphone", iPhoneLarge = "iphone-large", iPad = "ipad"

    /// Captura en vertical, en píxeles.
    public var portrait: CGSize {
        switch self {
        case .iPhone: CGSize(width: 1206, height: 2622)
        case .iPhoneLarge: CGSize(width: 1320, height: 2868)
        case .iPad: CGSize(width: 2064, height: 2752)
        }
    }

    /// El video tiene las suyas, y son las mismas para todos los iPhone.
    public var videoPortrait: CGSize { self == .iPad ? CGSize(width: 1200, height: 1600) : CGSize(width: 886, height: 1920) }

    /// En horizontal si la pantalla lo está.
    func pixels(like screen: CGSize, video: Bool = false) -> CGSize {
        let size = video ? videoPortrait : portrait
        return screen.width > screen.height ? CGSize(width: size.height, height: size.width) : size
    }

    /// Lo que puede durar un video para App Store, en segundos.
    public static let videoLength = 15.0...30.0
}

public struct Comparison: Sendable {
    /// Parte de la pantalla que cambia, de 0 a 1.
    public let changed: Double
    /// La captura atenuada, con las diferencias en rojo.
    public let image: CGImage
}

public enum Compare {
    /// Compara la captura con el diseño, que se ajusta a su tamaño.
    /// - tolerance: diferencia por canal (0-255) que se da por igual.
    /// - ignoreTop: parte superior que no se compara (0-1), para la barra de estado.
    public static func run(_ shot: CGImage, design: CGImage, tolerance: Int = 24,
                           ignoreTop: Double = 0) throws -> Comparison {
        let a = try Pixels(shot)
        let ratioA = Double(shot.width) / Double(shot.height)
        let ratioB = Double(design.width) / Double(design.height)
        guard abs(ratioA - ratioB) / ratioA < 0.02 else {
            throw SimctlError(L(
                "El diseño (\(design.width)×\(design.height)) no tiene las proporciones de la pantalla (\(shot.width)×\(shot.height)).",
                "The design (\(design.width)×\(design.height)) doesn’t match the screen’s proportions (\(shot.width)×\(shot.height))."))
        }
        let b = try Pixels(design, width: a.width, height: a.height)
        var output = a
        let firstRow = Int(Double(a.height) * min(max(ignoreTop, 0), 1))
        var changed = 0, total = 0
        for index in 0..<(a.width * a.height) {
            let p = index * 4
            // Fuera de las esquinas de la pantalla no hay nada que comparar.
            guard a.bytes[p + 3] == 255 else { continue }
            var differs = false
            if index / a.width >= firstRow {
                total += 1
                for channel in 0..<3 where abs(Int(a.bytes[p + channel]) - Int(b.bytes[p + channel])) > tolerance {
                    differs = true
                }
            }
            if differs {
                changed += 1
                output.bytes[p] = 255; output.bytes[p + 1] = 40; output.bytes[p + 2] = 60
            } else {
                for channel in 0..<3 {
                    output.bytes[p + channel] = UInt8(170 + Int(a.bytes[p + channel]) / 3)
                }
            }
        }
        guard let provider = CGDataProvider(data: Data(output.bytes) as CFData),
              let image = CGImage(
                width: a.width, height: a.height, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: a.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
            throw SimctlError(L("No se pudo dibujar la comparación.", "The comparison could not be drawn."))
        }
        return Comparison(changed: total == 0 ? 0 : Double(changed) / Double(total), image: image)
    }
}
