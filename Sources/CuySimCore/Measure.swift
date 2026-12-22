import CoreGraphics
import Foundation

/// Color de un píxel, en sRGB.
public struct PixelColor: Hashable, Sendable {
    public let red, green, blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public var hex: String { String(format: "#%02X%02X%02X", red, green, blue) }
    public var swiftUI: String { "Color(red: \(part(red)), green: \(part(green)), blue: \(part(blue)))" }
    public var uiKit: String { "UIColor(red: \(part(red)), green: \(part(green)), blue: \(part(blue)), alpha: 1)" }

    /// Tres decimales bastan para volver al mismo valor de 0 a 255.
    private func part(_ value: UInt8) -> String {
        String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), Double(value) / 255)
    }

    /// Color del píxel (x, y), contando desde arriba a la izquierda.
    public init?(_ image: CGImage, x: Int, y: Int) {
        guard (0..<image.width).contains(x), (0..<image.height).contains(y),
              let pixel = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
              let values = try? Pixels(pixel).bytes else { return nil }
        self.init(red: values[0], green: values[1], blue: values[2])
    }
}

/// Zona medida, en píxeles de la pantalla.
public struct Measurement: Hashable, Sendable {
    public let x, y, width, height: Int

    /// Incluye los píxeles de los dos extremos, en cualquier orden y sin salir de la pantalla.
    public init(from a: (x: Int, y: Int), to b: (x: Int, y: Int), screenWidth: Int, screenHeight: Int) {
        func clamp(_ value: Int, _ limit: Int) -> Int { min(max(value, 0), limit - 1) }
        let x0 = clamp(min(a.x, b.x), screenWidth), x1 = clamp(max(a.x, b.x), screenWidth)
        let y0 = clamp(min(a.y, b.y), screenHeight), y1 = clamp(max(a.y, b.y), screenHeight)
        x = x0
        y = y0
        width = x1 - x0 + 1
        height = y1 - y0 + 1
    }
}

public enum Points {
    /// Píxeles a puntos, con un decimal solo si hace falta: 48 px a 3x son «16»; 50 px, «16.7».
    public static func text(_ pixels: Int, scale: CGFloat) -> String {
        let value = (Double(pixels) / Double(scale) * 10).rounded() / 10
        return value == value.rounded() ? String(Int(value)) : String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
}

extension Simctl {
    /// Escala de la pantalla (2x o 3x).
    public static func screenScale(_ device: Device) async throws -> CGFloat? {
        guard let scale = try await profile(device)?["mainScreenScale"] as? NSNumber, scale.doubleValue > 0 else { return nil }
        return CGFloat(scale.doubleValue)
    }

    /// Ficha del modelo que trae Xcode.
    static func profile(_ device: Device) async throws -> [String: Any]? {
        struct Listing: Decodable {
            struct Entry: Decodable { let identifier: String; let bundlePath: String }
            let devicetypes: [Entry]
        }
        let list = try JSONDecoder().decode(Listing.self, from: await run(["list", "devicetypes", "--json"]))
        guard let path = list.devicetypes.first(where: { $0.identifier == device.type })?.bundlePath,
              let data = FileManager.default.contents(atPath: path + "/Contents/Resources/profile.plist") else { return nil }
        return try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }
}
