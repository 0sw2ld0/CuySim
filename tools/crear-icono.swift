// Convierte Design/icono-cuy.webp en un .iconset de macOS.
// Uso: swift tools/crear-icono.swift <original> <salida.iconset>
import AppKit

let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, nil)!
let art = CGImageSourceCreateImageAtIndex(source, 0, nil)!
let folder = URL(fileURLWithPath: CommandLine.arguments[2])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

/// Zona cuadrada del original que llena el icono: centro y lado, en píxeles y desde arriba.
func area(_ side: Int) -> (x: CGFloat, y: CGFloat, size: CGFloat) {
    switch side {
    case ...16: (630, 590, 560)     // ojos, nariz y boca
    case ...32: (585, 520, 780)     // cara y orejas, sin las rayitas verdes
    case ...64: (651, 615, 1080)    // dibujo completo (x 164-1138, y 132-1098), con poco margen
    default: (651, 615, 1190)       // dibujo completo
    }
}

/// El original trae una línea gris tenue con forma de cuadrado redondeado (x 67-1185, y 70-1199).
/// Solo se dibuja lo que queda dentro de esta zona; el resto es el negro del fondo.
let clean = CGRect(x: 76, y: 79, width: 1101, height: 1111)

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let side = points * scale
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.interpolationQuality = .high
        // Rejilla de macOS (824 de 1024), con el margen en píxeles enteros para un borde nítido.
        let margin = (CGFloat(side) * 100 / 1024).rounded(.down), body = CGFloat(side) - margin * 2
        let tile = CGRect(x: margin, y: margin, width: body, height: body)
        context.addPath(CGPath(roundedRect: tile, cornerWidth: body * 0.225, cornerHeight: body * 0.225, transform: nil))
        context.clip()
        // El fondo de la imagen es negro puro: el mismo color hace invisible la unión.
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        context.fill(tile)
        let zone = area(side), ratio = body / zone.size
        let width = CGFloat(art.width) * ratio, height = CGFloat(art.height) * ratio
        let origin = CGPoint(x: tile.midX - zone.x * ratio, y: tile.midY - height + zone.y * ratio)
        let inside = CGRect(x: origin.x + clean.minX * ratio, y: origin.y + height - clean.maxY * ratio,
                            width: clean.width * ratio, height: clean.height * ratio)
        context.addPath(CGPath(roundedRect: inside, cornerWidth: 250 * ratio, cornerHeight: 250 * ratio, transform: nil))
        context.clip()
        context.draw(art, in: CGRect(origin: origin, size: CGSize(width: width, height: height)))

        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
        try png.write(to: folder.appendingPathComponent(name))
    }
}
