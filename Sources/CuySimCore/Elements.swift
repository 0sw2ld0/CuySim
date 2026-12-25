import CoreGraphics
import Foundation
import SimulatorScreen

/// Algo que VoiceOver encuentra en la pantalla.
public struct ScreenElement: Equatable, Sendable {
    /// En una palabra: button, text, heading, field, switch, image, link, slider, group…
    public let role: String
    public let label: String
    public let value: String
    public let identifier: String
    public let hint: String
    public let enabled: Bool
    public let selected: Bool
    /// En puntos, desde arriba a la izquierda de la pantalla derecha.
    public let frame: CGRect

    public init(role: String, label: String = "", value: String = "", identifier: String = "", hint: String = "",
                enabled: Bool = true, selected: Bool = false, frame: CGRect) {
        self.role = role
        self.label = label
        self.value = value
        self.identifier = identifier
        self.hint = hint
        self.enabled = enabled
        self.selected = selected
        self.frame = frame
    }

    public var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }

    /// Se toca para que pase algo.
    public var isControl: Bool { ["button", "link", "field", "switch", "slider", "stepper", "picker", "menu"].contains(role) }

    /// Nombre corto de cada tipo. Los que no están se dejan como los llama Apple, sin el «AX».
    static func role(_ role: String, subrole: String?) -> String {
        if subrole == "AXSwitch" || subrole == "AXToggle" { return "switch" }
        return ["AXStaticText": "text", "AXTextField": "field", "AXTextArea": "field", "AXSecureTextField": "field", "AXSearchField": "field",
                "AXCheckBox": "switch", "AXPopUpButton": "picker", "AXMenuButton": "menu", "AXIncrementor": "stepper",
                "AXProgressIndicator": "progress"][role]
            ?? String(role.trimmingPrefix("AX")).lowercased()
    }
}

/// La pantalla como texto.
public struct ScreenReading: Equatable, Sendable {
    /// Nombre de la app que se ve.
    public let app: String
    /// Lo que mide la pantalla, en puntos.
    public let size: CGSize
    /// En el orden en que los recorre VoiceOver, según el árbol de accesibilidad.
    public let elements: [ScreenElement]

    public init(app: String, size: CGSize, elements: [ScreenElement]) {
        self.app = app
        self.size = size
        self.elements = elements
    }

    /// Los que tienen el centro a la vista. Una lista larga también cuenta lo que queda más abajo.
    public var visible: [ScreenElement] {
        let screen = CGRect(origin: .zero, size: size)
        return elements.filter { screen.contains($0.center) }
    }

    init?(_ raw: [[String: Any]]) {
        guard let root = raw.first, let frame = root["frame"] as? CGRect, frame.width > 0, frame.height > 0 else { return nil }
        func text(_ entry: [String: Any], _ key: String) -> String {
            (entry[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        app = text(root, "label")
        size = frame.size
        elements = raw.dropFirst().compactMap { entry in
            guard let frame = entry["frame"] as? CGRect, frame.width > 0, frame.height > 0 else { return nil }
            let element = ScreenElement(
                role: ScreenElement.role(text(entry, "role"), subrole: entry["subrole"] as? String),
                label: text(entry, "label"), value: text(entry, "value"), identifier: text(entry, "identifier"), hint: text(entry, "hint"),
                enabled: entry["enabled"] as? Bool ?? true, selected: entry["selected"] as? Bool ?? false, frame: frame)
            // Una caja que solo agrupa no dice nada, ni a VoiceOver ni a ti.
            if element.role == "group", element.label.isEmpty, element.value.isEmpty { return nil }
            return element
        }
    }
}

/// Cómo se busca un elemento.
public struct ElementQuery: Equatable, Sendable {
    public var label: String?
    public var identifier: String?
    public var role: String?

    public init(label: String? = nil, identifier: String? = nil, role: String? = nil) {
        self.label = label
        self.identifier = identifier
        self.role = role
    }

    private static func same(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    /// Si alguno se llama justo así, solo valen esos: «Guardar» no debe encontrar «Guardar como…».
    public func matches(in elements: [ScreenElement]) -> [ScreenElement] {
        var found = elements.filter { element in
            (role.map { Self.same(element.role, $0) } ?? true) && (identifier.map { element.identifier == $0 } ?? true)
        }
        if let label {
            let exact = found.filter { Self.same($0.label, label) }
            let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
            found = !exact.isEmpty ? exact : found.filter {
                $0.label.range(of: label, options: options) != nil || $0.value.range(of: label, options: options) != nil
            }
        }
        return found
    }

    public var text: String {
        [label.map(quoted), identifier.map { "#\($0)" }, role].compactMap { $0 }.joined(separator: " ")
    }

    /// El único que se puede tocar. Si hay dudas, explica cuáles son en vez de elegir uno.
    public func target(in elements: [ScreenElement]) throws -> ScreenElement {
        var found = matches(in: elements)
        // Una fila suele repetir su nombre en el texto que lleva dentro: se toca el control.
        if found.count > 1, case let controls = found.filter(\.isControl), !controls.isEmpty { found = controls }
        guard let first = found.first else {
            throw SimctlError(L("No se ve ningún elemento \(text). Mira qué hay con: cuysim elements",
                                "No \(text) element is on screen. See what’s there with: cuysim elements"))
        }
        guard found.count == 1 else {
            let list = found.prefix(5).map { "\($0.role) \(quoted($0.label)) (\(Int($0.center.x)), \(Int($0.center.y)))" }.joined(separator: ", ")
            throw SimctlError(L("Hay \(found.count) elementos \(text): \(list). Afina con --id o --role, o usa las coordenadas.",
                                "\(found.count) elements match \(text): \(list). Narrow it down with --id or --role, or use coordinates."))
        }
        return first
    }
}

extension Simctl {
    /// Lee la app que se ve. Tarda unas décimas, o unos segundos la primera vez.
    public static func elements(_ udid: String) async throws -> ScreenReading {
        let reading = await coreSimulator { folder, set in
            CuyReadSimulatorElements(udid, folder, set).flatMap { ScreenReading($0) }
        } ?? nil
        guard let reading else {
            throw SimctlError(L("No se pudo leer la pantalla. Comprueba que el simulador esté encendido y desbloqueado.",
                                "The screen couldn’t be read. Check that the simulator is on and unlocked."))
        }
        return reading
    }
}
