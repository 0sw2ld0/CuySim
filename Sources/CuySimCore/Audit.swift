import CoreGraphics
import Foundation

/// Algo que le complica la app a quien usa VoiceOver, ve poco o tiene poca precisión al tocar.
public struct AccessibilityIssue: Equatable, Sendable, Identifiable {
    public enum Kind: String, CaseIterable, Sendable {
        case missingLabel = "missing-label", fileNameLabel = "file-name-label", redundantLabel = "redundant-label"
        case smallTarget = "small-target", lowContrast = "low-contrast"
    }

    public let kind: Kind
    public let element: ScreenElement
    /// Posición del elemento en la lista que se revisó.
    public let index: Int
    /// Contraste medido, solo en `lowContrast`.
    public var contrast: Double?

    public var id: String { "\(kind.rawValue)-\(index)-\(element.identifier)-\(element.label)" }
    /// Sin nombre, VoiceOver no puede decir qué es. Lo demás estorba, pero se puede usar.
    public var isSerious: Bool { kind == .missingLabel }
}

/// Revisa una pantalla con reglas sencillas. No sustituye a probar la app con VoiceOver.
public enum AccessibilityAudit {
    /// Lado mínimo de un control en iOS, en puntos, según las guías de Apple. Lo que recomiendan es 44.
    public static let target: CGFloat = 28

    /// - elements: los que se ven.
    /// - shot: captura de la misma pantalla, para medir el contraste. Sin ella, no se mide.
    public static func run(_ elements: [ScreenElement], size: CGSize, shot: CGImage? = nil) -> [AccessibilityIssue] {
        let pixels = shot.flatMap { try? Pixels($0) }
        let screen = CGRect(origin: .zero, size: size)
        return elements.enumerated().flatMap { index, element -> [AccessibilityIssue] in
            var kinds: [(AccessibilityIssue.Kind, Double?)] = []
            if element.isControl || element.role == "image" {
                // En un campo vacío, VoiceOver lee el texto de ejemplo, que llega como valor.
                if element.label.isEmpty, element.role != "field" || element.value.isEmpty { kinds.append((.missingLabel, nil)) }
                else if isFileName(element.label) { kinds.append((.fileNameLabel, nil)) }
                else if element.role == "button", saysButton(element.label) { kinds.append((.redundantLabel, nil)) }
            }
            // Si asoma por un borde, no se sabe cuánto mide de verdad.
            if element.isControl, element.enabled, screen.contains(element.frame), min(element.frame.width, element.frame.height) < target - 0.5 {
                kinds.append((.smallTarget, nil))
            }
            // Un botón alto suele ser una ficha con una imagen: no se sabe qué parte es letra.
            if element.enabled, ["text", "heading", "button", "link"].contains(element.role), element.role != "button" || element.frame.height <= 60,
               !element.label.isEmpty, let pixels,
               // En un botón redondeado, las esquinas son del fondo de la pantalla.
               case let inside = element.role == "button" ? element.frame.insetBy(dx: element.frame.height * 0.3, dy: element.frame.height * 0.12) : element.frame,
               let measured = contrast(of: inside, in: pixels, scale: CGFloat(pixels.width) / size.width), measured.ratio < measured.needed {
                kinds.append((.lowContrast, measured.ratio))
            }
            return kinds.map { AccessibilityIssue(kind: $0.0, element: element, index: index, contrast: $0.1) }
        }
        .sorted { $0.isSerious && !$1.isSerious }
    }

    /// «star.fill», «ic_back» o «IMG_0231.PNG»: el nombre del dibujo, no lo que significa.
    static func isFileName(_ label: String) -> Bool {
        label.range(of: "^[A-Za-z0-9]+([._-][A-Za-z0-9]+)+$", options: .regularExpression) != nil
            && label.range(of: "[A-Za-z]", options: .regularExpression) != nil
            // «wi-fi» y «5-10» son palabras; una dirección web también se entiende.
            && (label.contains("_") || label.range(of: "\\.(png|jpe?g|pdf|svg|heic|webp|fill|circle|square|slash|rectangle|left|right|up|down|badge|plus|minus)($|\\.)",
                                                    options: [.regularExpression, .caseInsensitive]) != nil)
    }

    /// VoiceOver ya dice «botón» después del nombre. «Botón de acción» es el nombre de uno de verdad.
    static func saysButton(_ label: String) -> Bool {
        let words = label.lowercased().split { !$0.isLetter }, names: Set<Substring> = ["botón", "boton", "button"]
        guard words.count > 1 else { return false }
        return names.contains(words.last!) || names.contains(words.first!) && !["de", "del"].contains(words[1])
    }

    /// Contraste entre el fondo y lo que hay escrito encima, y el mínimo de las WCAG para ese tamaño de letra.
    /// `nil` si no hay un fondo liso con el que comparar, como en una foto.
    static func contrast(of frame: CGRect, in pixels: Pixels, scale: CGFloat) -> (ratio: Double, needed: Double)? {
        let area = CGRect(x: frame.minX * scale, y: frame.minY * scale, width: frame.width * scale, height: frame.height * scale)
            .intersection(CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height)).integral
        guard area.width >= 6, area.height >= 6 else { return nil }
        let (x0, x1) = (Int(area.minX), min(Int(area.maxX), pixels.width)), (y0, y1) = (Int(area.minY), min(Int(area.maxY), pixels.height))
        func offset(_ x: Int, _ y: Int) -> Int { (y * pixels.width + x) * 4 }

        // El fondo es el color que más se repite, juntando los casi iguales.
        var counts: [Int: (count: Int, red: Int, green: Int, blue: Int)] = [:]
        for y in y0..<y1 {
            for x in x0..<x1 {
                let p = offset(x, y), (r, g, b) = (Int(pixels.bytes[p]), Int(pixels.bytes[p + 1]), Int(pixels.bytes[p + 2]))
                var entry = counts[(r / 12) << 16 | (g / 12) << 8 | b / 12] ?? (0, 0, 0, 0)
                entry = (entry.count + 1, entry.red + r, entry.green + g, entry.blue + b)
                counts[(r / 12) << 16 | (g / 12) << 8 | b / 12] = entry
            }
        }
        let total = (x1 - x0) * (y1 - y0)
        guard let common = counts.values.max(by: { $0.count < $1.count }), common.count * 100 >= total * 35 else { return nil }
        let back = luminance(common.red / common.count, common.green / common.count, common.blue / common.count)

        // La letra: lo que más se separa del fondo, sin contar el suavizado de los bordes ni algún píxel suelto.
        var ratios: [Double] = [], tallest = 0, run = 0
        for y in y0..<y1 {
            var inked = false
            for x in x0..<x1 {
                let p = offset(x, y)
                let light = luminance(Int(pixels.bytes[p]), Int(pixels.bytes[p + 1]), Int(pixels.bytes[p + 2]))
                let ratio = (max(light, back) + 0.05) / (min(light, back) + 0.05)
                if ratio > 1.08 {
                    ratios.append(ratio)
                    inked = true
                }
            }
            run = inked ? run + 1 : 0
            tallest = max(tallest, run)
        }
        guard ratios.count >= max(12, total / 400) else { return nil }
        ratios.sort()
        // Una letra grande necesita menos: 24 puntos o más miden unos 17 de alto en mayúscula.
        let needed = CGFloat(tallest) / scale >= 17 ? 3.0 : 4.5
        return (ratios[Int(Double(ratios.count - 1) * 0.9)], needed)
    }

    private static let linear: [Double] = (0...255).map {
        let value = Double($0) / 255
        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    private static func luminance(_ r: Int, _ g: Int, _ b: Int) -> Double { 0.2126 * linear[r] + 0.7152 * linear[g] + 0.0722 * linear[b] }
}

extension Simctl {
    /// Lee la pantalla, la captura y la revisa.
    public static func audit(_ udid: String) async throws -> (reading: ScreenReading, issues: [AccessibilityIssue]) {
        async let shot = screenshot(udid, corners: false)
        let reading = try await elements(udid), image = try await shot
        return (reading, await Task.detached { AccessibilityAudit.run(reading.visible, size: reading.size, shot: image) }.value)
    }
}
