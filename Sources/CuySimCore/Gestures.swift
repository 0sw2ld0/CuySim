import CoreGraphics
import Foundation

/// Pantalla de un modelo, para pasar coordenadas a la escala de 0 a 1 que usa TouchInput.
public struct ScreenSize: Equatable, Sendable {
    public enum Unit: String, CaseIterable, Sendable { case points, pixels, percent }

    public let pixels: CGSize
    public let scale: CGFloat
    public init(pixels: CGSize, scale: CGFloat) { self.pixels = pixels; self.scale = scale }

    public func normalized(_ point: CGPoint, _ unit: Unit) throws -> CGPoint {
        let full = switch unit {
        case .points: CGSize(width: pixels.width / scale, height: pixels.height / scale)
        case .pixels: pixels
        case .percent: CGSize(width: 100, height: 100)
        }
        guard (0...full.width).contains(point.x), (0...full.height).contains(point.y) else {
            let width = Int(full.width.rounded()), height = Int(full.height.rounded())
            throw SimctlError(L("El punto \(Self.text(point)) queda fuera: la pantalla mide \(width) × \(height) (\(unit.rawValue)).",
                                "Point \(Self.text(point)) is off screen: it measures \(width) × \(height) (\(unit.rawValue))."))
        }
        return CGPoint(x: point.x / full.width, y: point.y / full.height)
    }

    private static func text(_ point: CGPoint) -> String { String(format: "%g, %g", point.x, point.y) }
}

extension Simctl {
    public static func screenSize(_ device: Device) async throws -> ScreenSize {
        let profile = try await profile(device)
        guard let width = profile?["mainScreenWidth"] as? NSNumber, let height = profile?["mainScreenHeight"] as? NSNumber,
              let scale = profile?["mainScreenScale"] as? NSNumber, width.doubleValue > 0, height.doubleValue > 0, scale.doubleValue > 0 else {
            throw SimctlError(L("No se sabe cuánto mide la pantalla de «\(device.name)».", "The screen size of “\(device.name)” is unknown."))
        }
        return ScreenSize(pixels: CGSize(width: width.doubleValue, height: height.doubleValue), scale: scale.doubleValue)
    }
}

/// Gestos completos, para órdenes y agentes. Los puntos van de 0 a 1.
extension TouchInput {
    /// Hacia dónde va el dedo.
    public enum Direction: String, CaseIterable, Sendable {
        case up, down, left, right
        public var start: CGPoint {
            switch self {
            case .up: CGPoint(x: 0.5, y: 0.7)
            case .down: CGPoint(x: 0.5, y: 0.3)
            case .left: CGPoint(x: 0.85, y: 0.5)
            case .right: CGPoint(x: 0.15, y: 0.5)
            }
        }
        public var end: CGPoint { CGPoint(x: 1 - start.x, y: 1 - start.y) }
    }

    public enum Key: String, CaseIterable, Sendable {
        case home, lock, `return`, delete, tab, escape, space, up, down, left, right

        /// Código USB HID, o nil si es un botón del teléfono.
        var usage: UInt32? {
            switch self {
            case .home, .lock: nil
            case .return: 0x28
            case .escape: 0x29
            case .delete: 0x2A
            case .tab: 0x2B
            case .space: 0x2C
            case .right: 0x4F
            case .left: 0x50
            case .down: 0x51
            case .up: 0x52
            }
        }
    }

    /// Entre dos movimientos: SimulatorKit descarta los que llegan antes de 16 ms.
    private static let step = 0.018

    public func tap(_ point: CGPoint, hold: TimeInterval = 0) async throws {
        touch(.down, at: point)
        // Aunque se cancele, el dedo se levanta.
        defer { touch(.up, at: point) }
        try await Task.sleep(for: .seconds(max(hold, 0.06)))
    }

    public func swipe(from start: CGPoint, to end: CGPoint, seconds: TimeInterval = 0.3) async throws {
        let steps = max(Int(seconds / Self.step), 3)
        touch(.down, at: start)
        defer { touch(.up, at: end) }
        for index in 1...steps {
            try await Task.sleep(for: .seconds(Self.step))
            touch(.move, at: Self.between(start, end, Double(index) / Double(steps)))
        }
        try await Task.sleep(for: .seconds(Self.step))
    }

    /// - scale: 2 acerca al doble y 0.5 aleja a la mitad.
    public func pinch(_ scale: Double, at center: CGPoint) async throws {
        let (from, to) = try Self.spreads(scale), steps = 25
        var fingers = Self.pair(around: center, spread: from)
        pinch(.down, fingers.0, fingers.1)
        defer { pinch(.up, fingers.0, fingers.1) }
        for index in 1...steps {
            try await Task.sleep(for: .seconds(Self.step))
            fingers = Self.pair(around: center, spread: from + (to - from) * Double(index) / Double(steps))
            pinch(.move, fingers.0, fingers.1)
        }
        // Una pausa al final evita que iOS siga con la inercia.
        try await Task.sleep(for: .milliseconds(100))
    }

    /// Pega el texto: así sale igual con cualquier idioma de teclado, y valen la ñ y los emojis.
    public func type(_ text: String, on udid: String) async throws {
        guard !text.isEmpty else { return }
        try await Simctl.setPasteboard(udid, text)
        let command: UInt32 = 0xE3, v: UInt32 = 0x19
        key(command, down: true)
        key(v, down: true)
        try await Task.sleep(for: .milliseconds(30))
        key(v, down: false)
        key(command, down: false)
    }

    public func press(_ key: Key) async throws {
        try send(key, down: true)
        try await Task.sleep(for: .milliseconds(60))
        try send(key, down: false)
    }

    private func send(_ key: Key, down: Bool) throws {
        if let usage = key.usage { return self.key(usage, down: down) }
        guard button(home: key == .home, down: down) else {
            throw SimctlError(L("Este Xcode no permite pulsar los botones del simulador.", "This Xcode can’t press the simulator’s buttons."))
        }
    }

    nonisolated static func between(_ a: CGPoint, _ b: CGPoint, _ part: Double) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part)
    }

    /// Separación de los dedos al empezar y al terminar, dentro de lo que cabe en la pantalla.
    nonisolated static func spreads(_ scale: Double) throws -> (Double, Double) {
        guard (0.125...8).contains(scale) else {
            throw SimctlError(L("La escala debe estar entre 0.125 y 8.", "The scale must be between 0.125 and 8."))
        }
        return scale >= 1 ? (0.8 / max(scale, 2), 0.8 / max(scale, 2) * scale) : (0.8, 0.8 * scale)
    }
}

extension Simctl {
    static func setPasteboard(_ udid: String, _ text: String) async throws {
        // Sin esto, una app abierta desde Finder pasaría la ñ y los emojis mal codificados.
        try await run(["pbcopy", udid], environment: ["LC_CTYPE": "UTF-8", "LC_ALL": "en_US.UTF-8"], input: Data(text.utf8))
    }
}
