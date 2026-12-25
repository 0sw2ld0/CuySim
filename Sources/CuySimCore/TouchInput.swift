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
    /// Los puntos se dan sobre la pantalla derecha; el simulador los quiere en vertical.
    public var orientation = ScreenOrientation.portrait

    /// `nil` si este Xcode no lo permite.
    public init?(_ udid: String) {
        guard let folder = Simctl.developerDir,
              let input = CuySimulatorInput(udid: udid, developerDir: folder, deviceSet: Simctl.deviceSet.last) else { return nil }
        self.input = input
    }

    /// - point: de 0 a 1, desde arriba a la izquierda.
    public func touch(_ phase: Phase, at point: CGPoint) {
        // El borde se decide al apoyar el dedo y vale para todo el gesto.
        if phase == .down { edge = orientation.native(Self.edge(at: point, landscape: orientation.isLandscape)) }
        input.touch(phase.raw, at: orientation.native(Self.clamped(point)), edge: edge)
    }

    /// Dos dedos: separarlos acerca y juntarlos aleja.
    public func pinch(_ phase: Phase, _ first: CGPoint, _ second: CGPoint) {
        input.pinch(phase.raw, first: orientation.native(Self.clamped(first)), second: orientation.native(Self.clamped(second)))
    }

    /// Un `NSEvent` de tecla.
    public func key(_ event: Any) { input.keyEvent(event) }

    /// Código USB HID.
    public func key(_ usage: UInt32, down: Bool) { input.key(usage, down: down) }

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
    nonisolated static func edge(at point: CGPoint, landscape: Bool = false) -> CuyScreenEdge {
        // La misma franja en puntos: en horizontal, la pantalla es más ancha que alta.
        let (across, along) = landscape ? (0.045, 0.014) : (0.02, 0.03)
        if point.y > 1 - max(across, 0.025) { return .bottom }
        if point.y < across { return .top }
        if point.x < along { return .left }
        if point.x > 1 - along { return .right }
        return .none
    }
}
