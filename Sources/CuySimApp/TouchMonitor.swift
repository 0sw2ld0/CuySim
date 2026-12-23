import AppKit
import CuySimCore

/// Reúne los toques mientras se graba: los de CuySim y los clics en la ventana del Simulador.
/// macOS deja observar el ratón en otras apps sin pedir permisos (el teclado sí los necesita, y
/// aquí no se usa).
@MainActor
final class TouchMonitor {
    private(set) var touches: [Touch] = []
    private var active = false
    private var screen: CGRect = .zero
    private var token: Any?
    /// `nil` si no se conocen las medidas de su ventana: entonces solo cuentan los toques hechos en CuySim.
    var window: SimulatorWindow?

    /// Los tiempos se guardan según el reloj del sistema; al terminar se pasan a los del video.
    init() {
        token = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            let time = event.timestamp, type = event.type
            guard let location = event.cgEvent?.location else { return }
            MainActor.assumeIsolated { self?.handle(type, at: location, time: time) }
        }
    }

    func stop() {
        if let token { NSEvent.removeMonitor(token) }
        token = nil
        if active { touches[touches.count - 1].lift(at: ProcessInfo.processInfo.systemUptime) }
        active = false
    }

    /// Un toque hecho sobre la pantalla que muestra CuySim.
    func add(_ phase: TouchInput.Phase, at point: CGPoint, time: TimeInterval) {
        switch phase {
        case .down:
            touches.append(Touch(.init(time: time, point: point)))
            active = true
        case .move where active: touches[touches.count - 1].move(.init(time: time, point: point))
        case .up where active:
            touches[touches.count - 1].lift(at: time)
            active = false
        default: break
        }
    }

    private func handle(_ type: NSEvent.EventType, at location: CGPoint, time: TimeInterval) {
        switch type {
        case .leftMouseDown:
            guard let bounds = simulatorWindow(under: location), let rect = window?.screenRect(in: bounds),
                  rect.contains(location) else { return }
            screen = rect
            add(.down, at: normalized(location), time: time)
        case .leftMouseDragged: add(.move, at: normalized(location), time: time)
        case .leftMouseUp: add(.up, at: normalized(location), time: time)
        default: break
        }
    }

    private func normalized(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max((point.x - screen.minX) / screen.width, 0), 1),
                y: min(max((point.y - screen.minY) / screen.height, 0), 1))
    }

    /// La ventana de más arriba en ese punto, si es del Simulador.
    private func simulatorWindow(under point: CGPoint) -> CGRect? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for info in list where info[kCGWindowLayer as String] as? Int == 0 {
            guard let dictionary = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary), bounds.contains(point) else { continue }
            let pid = info[kCGWindowOwnerPID as String] as? pid_t ?? 0
            let owner = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
            return owner == "com.apple.iphonesimulator" ? bounds : nil
        }
        return nil
    }

    /// Si el Simulador muestra el marco del teléfono (Window ▸ Show Device Bezels).
    static var showsBezels: Bool {
        CFPreferencesCopyAppValue("ShowChrome" as CFString, "com.apple.iphonesimulator" as CFString) as? Bool ?? true
    }
}
