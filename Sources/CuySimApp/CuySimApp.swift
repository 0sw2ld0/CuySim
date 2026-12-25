import CuySimCore
import SwiftUI

@main
struct CuySimApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = AppModel()
    @State private var shortcuts = GlobalShortcuts()
    @AppStorage("menuBar") private var showsMenuBar = true

    init() {
        // Las comillas y guiones «inteligentes» de macOS estropearían el JSON y el XML que escribas.
        for key in ["NSAutomaticQuoteSubstitutionEnabled", "NSAutomaticDashSubstitutionEnabled", "NSAutomaticTextReplacementEnabled"] {
            UserDefaults.standard.set(false, forKey: key)
        }
        // Sin esperar a la ventana: macOS puede abrir la app sin ella si la dejaste cerrada.
        delegate.model = model
        shortcuts.perform = { [model] in model.run($0) }
        model.start()
    }

    var body: some Scene {
        Window("CuySim", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 880, minHeight: 640)
        }
        .defaultSize(width: 1000, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(L("Capturar pantalla", "Take Screenshot")) { model.capture() }
                    .keyboardShortcut("s")
                    .disabled(!model.hasScreen)
                Button(model.isRecording ? L("Detener grabación", "Stop Recording") : L("Grabar video", "Record Video")) {
                    model.toggleRecording()
                }
                .keyboardShortcut("r")
                .disabled(!model.hasScreen && !model.isRecording)
            }
            CommandMenu(L("Teléfono", "Phone")) { PhoneCommands(model: model, withKeys: true) }
        }
        Window(L("Datos guardados", "Saved Data"), id: DefaultsWindow.id) {
            DefaultsWindow().environment(model)
        }
        .defaultSize(width: 860, height: 520)
        Settings { SettingsView().environment(shortcuts) }
        MenuBarExtra("CuySim", systemImage: model.isRecording ? "record.circle" : "iphone.gen3", isInserted: $showsMenuBar) {
            MenuBarContent(model: model)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?

    /// Salir espera a que cada simulador recupere su teclado, con un tope corto.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let waits = model?.finishBeforeQuitting { sender.reply(toApplicationShouldTerminate: true) } ?? false
        return waits ? .terminateLater : .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) { model?.stopRecordingNow() }
}
