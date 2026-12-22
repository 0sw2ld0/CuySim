import CuySimCore
import SwiftUI

@main
struct CuySimApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        Window("CuySim", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 860, minHeight: 640)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    model.finishBeforeQuitting()
                }
        }
        .defaultSize(width: 980, height: 780)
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
        }
    }
}
