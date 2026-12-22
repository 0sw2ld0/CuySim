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

    /// Dibuja un marco propio alrededor de la captura; no usa imágenes de Apple.
    public static func render(_ shot: CGImage, background: FrameBackground) throws -> CGImage {
        let width = CGFloat(shot.width), height = CGFloat(shot.height)
        let short = min(width, height)
        let bezel = (short * 0.032).rounded()
        let edge = (short * 0.008).rounded()
        let margin = background == .transparent ? 0 : (short * 0.14).rounded()
        let radius = try screenRadius(shot)
        let inset = bezel + edge + margin
        let size = CGSize(width: width + inset * 2, height: height + inset * 2)

        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw SimctlError(L("No se pudo dibujar el marco.", "The frame could not be drawn."))
        }
        func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
            CGColor(colorSpace: space, components: [r, g, b, a])!
        }
        let canvas = CGRect(origin: .zero, size: size)
        switch background {
        case .transparent: break
        case .white: context.setFillColor(color(1, 1, 1)); context.fill(canvas)
        case .black: context.setFillColor(color(0, 0, 0)); context.fill(canvas)
        case .gradient:
            let gradient = CGGradient(colorsSpace: space, colors: [
                color(0.98, 0.72, 0.35), color(0.85, 0.35, 0.33),
            ] as CFArray, locations: [0, 1])!
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size.height),
                                       end: CGPoint(x: size.width, y: 0), options: [])
        }

        let body = canvas.insetBy(dx: margin, dy: margin)
        func fill(_ rect: CGRect, radius: CGFloat, _ fillColor: CGColor) {
            context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.setFillColor(fillColor)
            context.fillPath()
        }
        let base = max(radius, short * 0.03)
        context.saveGState()
        if background != .transparent {
            context.setShadow(offset: CGSize(width: 0, height: -short * 0.02), blur: short * 0.06,
                              color: color(0, 0, 0, 0.35))
        }
        fill(body, radius: base + bezel + edge, color(0.36, 0.36, 0.38))
        context.restoreGState()
        fill(body.insetBy(dx: edge, dy: edge), radius: base + bezel, color(0.02, 0.02, 0.02))
        context.draw(shot, in: CGRect(x: inset, y: inset, width: width, height: height))

        guard let image = context.makeImage() else { throw SimctlError(L("No se pudo dibujar el marco.", "The frame could not be drawn.")) }
        return image
    }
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
