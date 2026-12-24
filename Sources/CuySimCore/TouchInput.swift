import CoreGraphics
import Foundation
import SimulatorScreen

/// Dedo y teclado para el simulador, sin pasar por su ventana.
@MainActor
public final class TouchInput {
    public enum Phase {
        case down, move, up
        fileprivate var raw: CuyTouchPhase { switch self { case .down: .down; case .move: .move; case .up: .up } }
    }

    private let input: CuySimulatorInput
    private var edge = CuyScreenEdge.none

    /// `nil` si este Xcode no lo permite.
    public init?(_ udid: String) {
        guard let folder = Simctl.developerDir,
              let input = CuySimulatorInput(udid: udid, developerDir: folder, deviceSet: Simctl.deviceSet.last) else { return nil }
        self.input = input
    }

    /// - point: de 0 a 1, desde arriba a la izquierda.
    public func touch(_ phase: Phase, at point: CGPoint) {
        // El borde se decide al apoyar el dedo y vale para todo el gesto.
        if phase == .down { edge = Self.edge(at: point) }
        input.touch(phase.raw, at: Self.clamped(point), edge: edge)
    }

    /// Dos dedos: separarlos acerca y juntarlos aleja.
    public func pinch(_ phase: Phase, _ first: CGPoint, _ second: CGPoint) {
        input.pinch(phase.raw, first: Self.clamped(first), second: Self.clamped(second))
    }

    /// Un `NSEvent` de tecla.
    public func key(_ event: Any) { input.keyEvent(event) }

    /// Código USB HID.
    public func key(_ usage: UInt32, down: Bool) { input.key(usage, down: down) }

    /// Cambia el idioma de teclado del simulador y espera a que se aplique.
    public func setKeyboardLanguage(_ language: String) async -> Bool {
        guard input.setKeyboardLanguage(language) else { return false }
        try? await Task.sleep(for: .milliseconds(700))
        return true
    }

    /// `false` si este Xcode no lo permite.
    func button(home: Bool, down: Bool) -> Bool { input.button(home ? .home : .lock, down: down) }

    nonisolated public static func clamped(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(point.x, 0), 1), y: min(max(point.y, 0), 1))
    }

    /// Dos dedos en horizontal, a la misma distancia del centro y siempre dentro de la pantalla.
    nonisolated public static func pair(around center: CGPoint, spread: CGFloat) -> (CGPoint, CGPoint) {
        let half = min(max(spread, 0.04), 0.9) / 2
        let x = min(max(center.x, half + 0.05), 0.95 - half), y = min(max(center.y, 0.08), 0.92)
        return (CGPoint(x: x - half, y: y), CGPoint(x: x + half, y: y))
    }

    /// iOS solo abre el inicio, las notificaciones o el Centro de control si el gesto nace en el borde.
    nonisolated static func edge(at point: CGPoint) -> CuyScreenEdge {
        if point.y > 0.975 { return .bottom }
        if point.y < 0.02 { return .top }
        if point.x < 0.03 { return .left }
        if point.x > 0.97 { return .right }
        return .none
    }
}

extension Simctl {
    /// Idioma del teclado que usa el simulador, como «es». `nil` si nunca se abrió un teclado.
    public static func keyboardLanguage(_ udid: String) async throws -> String? {
        try parseKeyboardLanguage(await run(["spawn", udid, "defaults", "export", "com.apple.keyboard.preferences", "-"]))
    }

    static func parseKeyboardLanguage(_ data: Data) throws -> String? {
        let values = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        // El primero es el actual, como «es_419@sw=QWERTY-Spanish;hw=Automatic». El de emojis no es un idioma.
        return (values?["KeyboardsCurrentAndNext"] as? [String])?
            .first { !$0.hasPrefix("emoji") }
            .map { String($0.prefix { $0.isLetter }) }
    }
}
