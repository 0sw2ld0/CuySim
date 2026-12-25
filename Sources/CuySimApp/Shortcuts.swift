import AppKit
import Carbon
import CuySimCore
import SwiftUI

/// Lo que se puede hacer desde la barra de menús y con un atajo, aunque uses otra app.
enum GlobalAction: String, CaseIterable, Codable {
    case capture, record, turnLeft, turnRight, appearance, shake, memoryWarning

    var label: String {
        switch self {
        case .capture: L("Capturar pantalla", "Take Screenshot")
        case .record: L("Grabar o detener", "Start or Stop Recording")
        case .turnLeft: L("Girar a la izquierda", "Rotate Left")
        case .turnRight: L("Girar a la derecha", "Rotate Right")
        case .appearance: L("Cambiar entre claro y oscuro", "Toggle Light and Dark")
        case .shake: L("Agitar", "Shake")
        case .memoryWarning: L("Avisar de poca memoria", "Simulate Memory Warning")
        }
    }
}

extension AppModel {
    func run(_ action: GlobalAction) {
        guard hasScreen || (action == .record && isRecording) else { return }
        switch action {
        case .capture: capture()
        case .record: toggleRecording()
        case .turnLeft: turn(left: true)
        case .turnRight: turn(left: false)
        case .appearance: toggleAppearance()
        case .shake: shake()
        case .memoryWarning: simulateMemoryWarning()
        }
    }
}

struct Shortcut: Codable, Equatable {
    let key: UInt32
    /// Con los valores de Carbon.
    let modifiers: UInt32
    /// Como se escribe: «⌥⌘S».
    let text: String

    /// `nil` si no lleva ⌘, ⌃ ni ⌥: una tecla suelta dejaría de escribir en las demás apps.
    init?(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let isFunction = (event.specialKey?.unicodeScalar.value).map { (0xF704...0xF70F).contains($0) } ?? false
        guard isFunction || !flags.isDisjoint(with: [.command, .control, .option]) else { return nil }
        var (modifiers, text) = (0, "")
        for (flag, value, symbol) in [(NSEvent.ModifierFlags.control, controlKey, "⌃"), (.option, optionKey, "⌥"),
                                      (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")] where flags.contains(flag) {
            modifiers |= value
            text += symbol
        }
        key = UInt32(event.keyCode)
        self.modifiers = UInt32(modifiers)
        self.text = text + Self.name(event)
    }

    private static func name(_ event: NSEvent) -> String {
        let names: [NSEvent.SpecialKey: String] = [
            .leftArrow: "←", .rightArrow: "→", .upArrow: "↑", .downArrow: "↓", .carriageReturn: "↩", .enter: "⌤", .tab: "⇥",
            .backTab: "⇥", .home: "↖", .end: "↘", .pageUp: "⇞", .pageDown: "⇟", .deleteForward: "⌦"]
        if let special = event.specialKey {
            if let name = names[special] { return name }
            if (0xF704...0xF70F).contains(special.unicodeScalar.value) { return "F\(special.unicodeScalar.value - 0xF703)" }
        }
        let text = event.characters(byApplyingModifiers: []) ?? event.charactersIgnoringModifiers ?? "?"
        return text == " " ? L("Espacio", "Space") : text.uppercased()
    }
}

/// Atajos que funcionan con cualquier app delante. Carbon los registra sin pedir permisos.
@MainActor
@Observable
final class GlobalShortcuts {
    private(set) var assigned: [GlobalAction: Shortcut] = [:]
    /// Los que macOS no dejó registrar.
    private(set) var failed: Set<GlobalAction> = []
    @ObservationIgnored var perform: (GlobalAction) -> Void = { _ in }
    @ObservationIgnored private var registered: [EventHotKeyRef] = []
    @ObservationIgnored private var handler: EventHandlerRef?

    init() {
        if let data = UserDefaults.standard.data(forKey: "shortcuts"),
           let saved = try? JSONDecoder().decode([String: Shortcut].self, from: data) {
            assigned = Dictionary(uniqueKeysWithValues: saved.compactMap { key, value in GlobalAction(rawValue: key).map { ($0, value) } })
        }
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            var id = EventHotKeyID()
            guard let context, GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                                 MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr else { return OSStatus(eventNotHandledErr) }
            let shortcuts = Unmanaged<GlobalShortcuts>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated {
                if GlobalAction.allCases.indices.contains(Int(id.id)) { shortcuts.perform(GlobalAction.allCases[Int(id.id)]) }
            }
            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handler)
        register()
    }

    /// Un mismo atajo solo sirve para una cosa: se queda con él la última.
    func assign(_ shortcut: Shortcut?, to action: GlobalAction) {
        if let shortcut { assigned = assigned.filter { $0.value.key != shortcut.key || $0.value.modifiers != shortcut.modifiers } }
        assigned[action] = shortcut
        UserDefaults.standard.set(try? JSONEncoder().encode(Dictionary(uniqueKeysWithValues: assigned.map { ($0.key.rawValue, $0.value) })),
                                  forKey: "shortcuts")
        register()
    }

    /// Mientras eliges uno, los demás no deben dispararse.
    func pause() {
        registered.forEach { UnregisterEventHotKey($0) }
        registered = []
    }

    func register() {
        pause()
        failed = []
        for (index, action) in GlobalAction.allCases.enumerated() {
            guard let shortcut = assigned[action] else { continue }
            var reference: EventHotKeyRef?
            // «CuyS»
            let id = EventHotKeyID(signature: 0x4375_7953, id: UInt32(index))
            if RegisterEventHotKey(shortcut.key, shortcut.modifiers, id, GetApplicationEventTarget(), 0, &reference) == noErr, let reference {
                registered.append(reference)
            } else { failed.insert(action) }
        }
    }
}

struct SettingsView: View {
    @Environment(GlobalShortcuts.self) private var shortcuts
    @AppStorage("menuBar") private var showsMenuBar = true

    var body: some View {
        Form {
            Section {
                Toggle(L("Mostrar CuySim en la barra de menús", "Show CuySim in the menu bar"), isOn: $showsMenuBar)
            }
            Section {
                ForEach(GlobalAction.allCases, id: \.self) { action in
                    LabeledContent(action.label) { ShortcutField(action: action) }
                    if shortcuts.failed.contains(action) {
                        Label(L("macOS no deja usar este atajo. Prueba otro.", "macOS won’t allow this shortcut. Try another."),
                              systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } header: { Text(L("Atajos", "Shortcuts")) } footer: {
                Text(L("Funcionan aunque estés en otra app, mientras CuySim esté abierta.",
                       "They work even while you use another app, as long as CuySim is open."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ShortcutField: View {
    @Environment(GlobalShortcuts.self) private var shortcuts
    let action: GlobalAction
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button(monitor != nil ? L("Pulsa las teclas…", "Press the keys…") : shortcuts.assigned[action]?.text ?? L("Elegir…", "Choose…")) {
                monitor == nil ? listen() : stop()
            }
            .accessibilityLabel(L("Atajo para \(action.label)", "Shortcut for \(action.label)"))
            .accessibilityValue(shortcuts.assigned[action]?.text ?? L("ninguno", "none"))
            if shortcuts.assigned[action] != nil, monitor == nil {
                Button { shortcuts.assign(nil, to: action) } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityLabel(L("Quitar el atajo", "Remove shortcut"))
            }
        }
        .onDisappear(perform: stop)
    }

    private func listen() {
        shortcuts.pause()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { event in
            // Un clic en cualquier sitio lo deja como estaba.
            guard event.type == .keyDown else {
                DispatchQueue.main.async { stop() }
                return event
            }
            if event.keyCode == UInt16(kVK_Escape) { stop() } else if let shortcut = Shortcut(event) {
                stop()
                shortcuts.assign(shortcut, to: action)
            } else { NSSound.beep() }
            return nil
        }
    }

    private func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        shortcuts.register()
    }
}

/// Las órdenes del teléfono, iguales en el menú de la app, en la barra de menús y en la ventana.
struct PhoneCommands: View {
    let model: AppModel
    /// En el menú de la app llevan atajo, casi todos los del Simulador.
    var withKeys = false

    var body: some View {
        Group {
            item(.turnLeft, "rotate.left", KeyboardShortcut(.leftArrow, modifiers: [.command, .option]))
            item(.turnRight, "rotate.right", KeyboardShortcut(.rightArrow, modifiers: [.command, .option]))
            item(.shake, "iphone.gen3.radiowaves.left.and.right", KeyboardShortcut("z", modifiers: [.command, .control]))
            item(.memoryWarning, "memorychip", KeyboardShortcut("m", modifiers: [.command, .shift]))
            item(.appearance, "circle.lefthalf.filled", KeyboardShortcut("a", modifiers: [.command, .shift]))
        }
        .disabled(!model.hasScreen)
        Divider()
        Button(L("Botón de inicio", "Home Button")) { model.press(.home) }.disabled(model.input == nil)
        Button(L("Bloquear", "Lock")) { model.press(.lock) }.disabled(model.input == nil)
        Divider()
        Button(L("Apagar", "Shut Down") + (model.selected.map { " " + quoted($0.name) } ?? "")) { model.shutDown() }
            .disabled(!model.hasScreen || !model.canShutDown)
        Button(L("Apagar los demás", "Shut Down Others") + (model.others.isEmpty ? "" : " (\(model.others.count))")) { model.shutDownOthers() }
            .disabled(model.others.isEmpty)
    }

    private func item(_ action: GlobalAction, _ icon: String, _ key: KeyboardShortcut) -> some View {
        Button { model.run(action) } label: { Label(action.label, systemImage: icon) }
            .keyboardShortcut(withKeys ? key : nil)
    }
}

/// Icono de la barra de menús.
struct MenuBarContent: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(model.selected.map { $0.isBooted ? $0.name : L("\($0.name), apagado", "\($0.name), off") } ?? L("Sin simulador", "No simulator"))
        Divider()
        Button(GlobalAction.capture.label) { model.run(.capture) }.disabled(!model.hasScreen)
        Button(model.isRecording ? L("Detener grabación", "Stop Recording") : L("Grabar video", "Record Video")) { model.run(.record) }
            .disabled(!model.hasScreen && !model.isRecording || model.isSavingVideo)
        Divider()
        PhoneCommands(model: model)
        Divider()
        Button(L("Abrir CuySim", "Open CuySim")) {
            openWindow(id: "main")
            NSApp.activate()
        }
        Button(L("Salir de CuySim", "Quit CuySim")) { NSApp.terminate(nil) }
    }
}
