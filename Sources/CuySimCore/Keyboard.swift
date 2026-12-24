import Foundation
import SimulatorScreen

/// Lo que iOS tiene apuntado sobre su teclado.
public struct KeyboardState: Equatable, Sendable {
    /// Teclado actual, con su variante, como «es_419». `nil` si no se sabe.
    public var current: String?
    /// Cuándo lo apuntó. iOS no apunta un cambio hecho sin ningún campo abierto, así que `current` puede ser antiguo.
    public var updated: Date?

    public init(current: String?, updated: Date?) {
        self.current = current
        self.updated = updated
    }
}

/// Recuerda qué teclado tenía un simulador antes de que CuySim lo cambiara. Se guarda en disco
/// para poder devolverlo aunque CuySim se cierre de golpe o el simulador se apague.
public struct KeyboardNote: Codable, Equatable, Sendable {
    public let original: String
    /// Idiomas que puso CuySim, como «en».
    public private(set) var applied: Set<String>
    /// Cuándo se devolvió. Lo que iOS apuntara antes ya no vale.
    public private(set) var restoredAt: Date?

    public var isRestored: Bool { restoredAt != nil }

    static func language(_ keyboard: String) -> String { String(keyboard.prefix { $0.isLetter }) }

    /// Qué teclado pedir para escribir en `language` y qué apuntar antes. Sin apunte si no hará falta devolver nada.
    public static func plan(_ language: String, over state: KeyboardState, previous: KeyboardNote?) -> (keyboard: String, note: KeyboardNote?) {
        guard let original = keyboard(state, previous) else { return (language, nil) }
        // Ya usa ese idioma: se conserva su variante.
        let same = self.language(original) == language
        if var note = previous, !note.isRestored, original == note.original {
            note.applied.insert(language)
            return (same ? original : language, note)
        }
        return same ? (original, nil) : (language, KeyboardNote(original: original, applied: [language]))
    }

    /// El teclado del usuario: el actual, salvo que lo pusiera CuySim o que iOS aún no haya apuntado la devolución.
    static func keyboard(_ state: KeyboardState, _ note: KeyboardNote?) -> String? {
        guard let note else { return state.current }
        return note.isSuperseded(by: state) ? state.current : note.original
    }

    /// El usuario eligió después otro teclado: no hay nada que devolver.
    public func isSuperseded(by state: KeyboardState) -> Bool {
        if let restoredAt { return (state.updated ?? .distantPast) > restoredAt }
        guard let current = state.current, current != original else { return false }
        return !applied.contains(Self.language(current))
    }

    /// Devuelto, y lo que dice iOS ya basta para saber qué teclado hay: el apunte sobra.
    public func isSettled(by state: KeyboardState) -> Bool {
        isRestored && (isSuperseded(by: state) || state.current == original)
    }

    public func restored(at date: Date = Date()) -> KeyboardNote {
        var note = self
        note.restoredAt = date
        return note
    }
}

extension Simctl {
    public static func keyboardState(_ udid: String) async throws -> KeyboardState {
        var state = try parseKeyboardState(await run(["spawn", udid, "defaults", "export", "com.apple.keyboard.preferences", "-"]))
        if state.current == nil {
            // Nunca se abrió un teclado: iOS empezará por el primero de la lista.
            state.current = try parseFirstKeyboard(await run(["spawn", udid, "defaults", "export", "-g", "-"]))
        }
        return state
    }

    /// Si simctl tarda más de `limit`, porque el Mac va cargado o el simulador no responde, se lee el archivo
    /// de ajustes, que va unos segundos por detrás.
    public static func keyboardState(_ device: Device, limit: Duration) async -> KeyboardState? {
        await withCheckedContinuation { continuation in
            let answer = FirstAnswer(continuation)
            Task { if let state = try? await keyboardState(device.udid) { answer.give(state) } }
            Task {
                try? await Task.sleep(for: limit)
                let file = device.dataPath.map { URL(fileURLWithPath: $0 + "/Library/Preferences/com.apple.keyboard.preferences.plist") }
                answer.give(file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? parseKeyboardState($0) })
            }
        }
    }

    static func parseKeyboardState(_ data: Data) throws -> KeyboardState {
        let values = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        return KeyboardState(current: keyboard(values?["KeyboardsCurrentAndNext"]), updated: values?["KeyboardInputModeUpdateDate"] as? Date)
    }

    static func parseFirstKeyboard(_ data: Data) throws -> String? {
        keyboard((try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])?["AppleKeyboards"])
    }

    /// El primero es el actual, como «es_419@sw=QWERTY-Spanish;hw=Automatic». El de emojis no es un idioma.
    private static func keyboard(_ list: Any?) -> String? {
        (list as? [String])?.first { !$0.hasPrefix("emoji") }.map { String($0.prefix { $0 != "@" }) }
    }

    /// Cambia el teclado: un idioma, como «es», o una variante, como «es_419». iOS tarda hasta medio segundo en aplicarlo.
    /// `false` si el simulador está apagado o este Xcode no lo permite. `nil` si no respondió: quizá lo aplique después.
    public static func setKeyboard(_ udid: String, _ keyboard: String, limit: Duration = .seconds(3)) async -> Bool? {
        await withCheckedContinuation { continuation in
            let answer = FirstAnswer(continuation)
            // Con el simulador a medio encender, la llamada puede no volver nunca.
            DispatchQueue.global(qos: .userInitiated).async {
                answer.give(developerDir.map { CuySetSimulatorKeyboard(udid, $0, deviceSet.last, keyboard) } ?? false)
            }
            Task {
                try? await Task.sleep(for: limit)
                answer.give(nil)
            }
        }
    }
}

/// Se queda con la primera respuesta, sin esperar a la otra.
private final class FirstAnswer<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Never>?

    init(_ continuation: CheckedContinuation<Value, Never>) { self.continuation = continuation }

    func give(_ value: Value) {
        let waiting = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(returning: value)
    }
}
