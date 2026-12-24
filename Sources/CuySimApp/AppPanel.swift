import CuySimCore
import SwiftUI
import UniformTypeIdentifiers

extension AppModel {
    var targetApp: SimApp? { apps.first { $0.bundleID == targetID } }

    /// Se repite mientras la pestaña está abierta, para ver las apps que instales con Xcode.
    func watchApps() async {
        while !Task.isCancelled {
            if hasScreen, let id = selectedID {
                await refreshApps()
                if let size = try? await Simctl.textSize(id), selectedID == id, size != textSize { textSize = size }
                if let on = try? await Simctl.increasesContrast(id), selectedID == id, on != highContrast { highContrast = on }
                await refreshTools(id)
            }
            try? await Task.sleep(for: .seconds(4))
        }
    }

    func refreshApps() async {
        guard let id = selectedID, let found = try? await Simctl.apps(id), selectedID == id else { return }
        if found != apps { apps = found }
        if targetApp == nil {
            let last = UserDefaults.standard.string(forKey: "app")
            targetID = (found.first { $0.bundleID == last } ?? found.first)?.bundleID
        }
    }

    func chooseApp(_ bundleID: String?) {
        targetID = bundleID
        UserDefaults.standard.set(bundleID, forKey: "app")
    }

    func resetKeychain(_ device: Device) {
        act(L("Llavero de \(device.name) borrado", "\(device.name) keychain erased")) { _ in
            try await Simctl.resetKeychain(device.udid)
        }
    }

    func act(_ done: String, _ action: @escaping (String) async throws -> Void) {
        perform { id in
            try await action(id)
            self.notice = done
            try? await Task.sleep(for: .seconds(3))
            if self.notice == done { self.notice = nil }
        }
    }

    func launchApp() {
        guard let app = targetApp else { return }
        act(L("\(app.name) abierta", "\(app.name) opened")) { try await Simctl.launch($0, app.bundleID) }
    }

    func quitApp() {
        guard let app = targetApp else { return }
        act(L("\(app.name) cerrada", "\(app.name) closed")) { try await Simctl.terminate($0, app.bundleID) }
    }

    func sendPush() {
        guard let app = targetApp else { return }
        do {
            let payload = pushUsesJSON ? try Push.validated(Data(pushJSON.utf8)) : try Push.payload(title: pushTitle, body: pushBody)
            act(L("Notificación enviada", "Notification sent")) { try await Simctl.push($0, app.bundleID, payload: payload) }
        } catch { report(error) }
    }

    /// Al pasar a JSON se parte de lo que ya estaba escrito.
    func setPushUsesJSON(_ enabled: Bool) {
        if enabled, let data = try? Push.payload(title: pushTitle, body: pushBody) { pushJSON = String(decoding: data, as: UTF8.self) }
        pushUsesJSON = enabled
    }

    func openLink() {
        let link = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !link.isEmpty else { return }
        act(L("Enlace abierto", "Link opened")) { id in
            try await Simctl.open(id, link: link)
            self.recentLinks = Array(([link] + self.recentLinks.filter { $0 != link }).prefix(8))
            UserDefaults.standard.set(self.recentLinks, forKey: "links")
        }
    }

    func setPermission(_ action: Permission.Action) {
        guard let app = targetApp else { return }
        let permission = permission
        let done = switch action {
        case .grant: L("Permiso concedido", "Permission granted")
        case .revoke: L("Permiso denegado", "Permission denied")
        case .reset: L("La app volverá a preguntar", "The app will ask again")
        }
        act(done) { try await Simctl.setPermission($0, app.bundleID, permission, action) }
    }

    func setTextSize(_ size: TextSize) {
        guard size != textSize else { return }
        textSize = size
        perform { try await Simctl.setTextSize($0, size) }
    }

    func setHighContrast(_ enabled: Bool) {
        highContrast = enabled
        perform { try await Simctl.setIncreasesContrast($0, enabled) }
    }

    func chooseMedia() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .movie, .vCard]
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { addMedia(panel.urls) }
    }

    func addMedia(_ files: [URL]) {
        act(L("Añadido al simulador", "Added to the simulator")) { try await Simctl.addMedia($0, files) }
    }
}

struct AppPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    /// El simulador se fija al pedir la confirmación: no cambia aunque elijas otro.
    @State private var keychainDevice: Device?
    @State private var removedApp: InstalledApp?

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            Form {
                Section(L("App", "App")) {
                    if model.apps.isEmpty {
                        Text(L("No hay apps tuyas en este simulador. Instala una desde Xcode.",
                               "None of your apps are on this simulator. Install one from Xcode."))
                            .foregroundStyle(.secondary)
                    } else {
                        Picker(L("App de prueba", "Test app"), selection: Binding(get: { model.targetID }, set: { model.chooseApp($0) })) {
                            ForEach(model.apps) { Text($0.name).tag(Optional($0.bundleID)) }
                        }
                        HStack {
                            Button(L("Abrir", "Open")) { model.launchApp() }
                            Button(L("Cerrar", "Close")) { model.quitApp() }
                            Button(L("Datos guardados…", "Saved Data…")) { openWindow(id: DefaultsWindow.id) }
                                .help(L("Ver y cambiar sus UserDefaults", "View and change its UserDefaults"))
                        }
                        HStack {
                            Button(L("Ver su carpeta", "Show Its Folder")) { model.showDataFolder() }
                                .help(L("Abre en Finder los archivos que guarda la app", "Opens the files the app stores in Finder"))
                            Button(L("Desinstalar…", "Uninstall…"), role: .destructive) {
                                if let app = model.targetApp, let device = model.selected { removedApp = .init(app: app, device: device) }
                            }
                        }
                        .disabled(model.targetApp == nil)
                    }
                }
                RelaunchSection()
                Section {
                    if model.pushUsesJSON {
                        TextEditor(text: $model.pushJSON)
                            .font(.system(.callout, design: .monospaced))
                            .frame(height: 130)
                            .accessibilityLabel(L("Contenido JSON", "JSON payload"))
                    } else {
                        TextField(L("Título", "Title"), text: $model.pushTitle)
                        TextField(L("Mensaje", "Message"), text: $model.pushBody)
                    }
                    Toggle(L("Editar como JSON", "Edit as JSON"), isOn: Binding(
                        get: { model.pushUsesJSON }, set: { model.setPushUsesJSON($0) }))
                    Button(L("Enviar notificación", "Send Notification")) { model.sendPush() }
                        .disabled(model.targetApp == nil || (!model.pushUsesJSON && model.pushBody.isEmpty))
                } header: { Text(L("Notificación push", "Push Notification")) } footer: {
                    footnote(L("Solo aparece si ya aceptaste las notificaciones de la app en el simulador.",
                               "It only shows if you already allowed the app’s notifications in the simulator."))
                }
                Section(L("Enlace", "Link")) {
                    TextField(L("Dirección", "Address"), text: $model.link, prompt: Text(verbatim: L("miapp://perfil/42", "myapp://profile/42")))
                        .onSubmit { model.openLink() }
                    HStack {
                        Button(L("Abrir enlace", "Open Link")) { model.openLink() }.disabled(model.link.isEmpty)
                        if !model.recentLinks.isEmpty {
                            Menu(L("Recientes", "Recent")) {
                                ForEach(model.recentLinks, id: \.self) { link in Button(link) { model.link = link } }
                            }
                            .fixedSize()
                        }
                    }
                }
                Section {
                    Picker(L("Permiso", "Permission"), selection: $model.permission) {
                        ForEach(Permission.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    HStack {
                        Button(L("Permitir", "Allow")) { model.setPermission(.grant) }
                        Button(L("Denegar", "Deny")) { model.setPermission(.revoke) }
                        Button(L("Volver a preguntar", "Ask Again")) { model.setPermission(.reset) }
                    }
                    .disabled(model.targetApp == nil)
                } header: { Text(L("Permisos", "Permissions")) } footer: {
                    footnote(L("iOS puede cerrar la app al cambiarlos. Apple no permite cambiar aquí la cámara ni las notificaciones.",
                               "iOS may close the app when they change. Apple doesn’t allow changing camera or notifications here."))
                }
                Section(L("Texto y accesibilidad", "Text and Accessibility")) {
                    let sizes = TextSize.allCases
                    LabeledContent(L("Tamaño del texto", "Text size")) { Text(model.textSize.label) }
                    Slider(value: Binding(
                        get: { Double(sizes.firstIndex(of: model.textSize) ?? 3) },
                        set: { model.setTextSize(sizes[Int($0.rounded())]) }
                    ), in: 0...Double(sizes.count - 1), step: 1)
                    .labelsHidden()
                    .accessibilityLabel(L("Tamaño del texto", "Text size"))
                    Toggle(L("Aumentar contraste", "Increase contrast"), isOn: Binding(
                        get: { model.highContrast }, set: { model.setHighContrast($0) }))
                    AccessibilityToggles()
                }
                Section(L("Animaciones", "Animations")) {
                    Toggle(L("Animaciones lentas", "Slow animations"), isOn: Binding(
                        get: { model.slowAnimations }, set: { model.setSlowAnimations($0) }))
                    footnote(L("Van unas 10 veces más despacio, para ver cada paso.", "They run about 10 times slower, so you can see every step."))
                }
                Section(L("Fotos y contactos", "Photos and Contacts")) {
                    Button(L("Añadir archivos…", "Add Files…")) { model.chooseMedia() }
                    footnote(L("También puedes arrastrarlos aquí: imágenes, videos o contactos (.vcf).",
                               "You can also drop them here: images, videos or contacts (.vcf)."))
                }
                Section(L("Llavero del simulador", "Simulator Keychain")) {
                    Button(L("Borrar el llavero…", "Erase Keychain…"), role: .destructive) { keychainDevice = model.selected }
                    footnote(L("Borra las contraseñas y sesiones de todas las apps del simulador, no solo de la elegida arriba.",
                               "Erases the passwords and sessions of every app on the simulator, not just the one chosen above."))
                }
            }
            .formStyle(.grouped)
            if let notice = model.notice {
                Divider()
                Label(notice, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .frame(maxWidth: .infinity)
                    .padding(10)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.addMedia(urls)
            return !urls.isEmpty
        }
        .task(id: model.selectedID) { await model.watchApps() }
        .confirmationDialog(
            L("¿Borrar el llavero de «\(keychainDevice?.name ?? "")»?", "Erase the keychain of “\(keychainDevice?.name ?? "")”?"),
            isPresented: Binding(get: { keychainDevice != nil }, set: { if !$0 { keychainDevice = nil } }),
            presenting: keychainDevice
        ) { device in
            Button(L("Borrar el llavero", "Erase Keychain"), role: .destructive) { model.resetKeychain(device) }
            Button(L("Cancelar", "Cancel"), role: .cancel) {}
        } message: { _ in
            Text(L("Afecta a todas las apps de este simulador: tendrás que volver a iniciar sesión en ellas. No se puede deshacer.",
                   "It affects every app on this simulator: you’ll have to sign in again. This can’t be undone."))
        }
        .confirmationDialog(
            L("¿Desinstalar «\(removedApp?.app.name ?? "")»?", "Uninstall “\(removedApp?.app.name ?? "")”?"),
            isPresented: Binding(get: { removedApp != nil }, set: { if !$0 { removedApp = nil } }),
            presenting: removedApp
        ) { app in
            Button(L("Desinstalar", "Uninstall"), role: .destructive) { model.uninstall(app) }
            Button(L("Cancelar", "Cancel"), role: .cancel) {}
        } message: { app in
            Text(L("Se borrará de «\(app.device.name)» con todos sus datos. No se puede deshacer.",
                   "It will be removed from “\(app.device.name)” with all its data. This can’t be undone."))
        }
    }

    private func footnote(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private extension Permission {
    var label: String {
        switch self {
        case .all: L("Todos", "All")
        case .calendar: L("Calendario", "Calendar")
        case .contacts: L("Contactos", "Contacts")
        case .contactsLimited: L("Contactos (limitado)", "Contacts (limited)")
        case .location: L("Ubicación al usar la app", "Location while using")
        case .locationAlways: L("Ubicación siempre", "Location always")
        case .photos: L("Fotos", "Photos")
        case .photosAdd: L("Fotos (solo añadir)", "Photos (add only)")
        case .mediaLibrary: L("Música y multimedia", "Media library")
        case .microphone: L("Micrófono", "Microphone")
        case .motion: L("Movimiento y actividad", "Motion and fitness")
        case .reminders: L("Recordatorios", "Reminders")
        case .siri: "Siri"
        }
    }
}

private extension TextSize {
    var label: String {
        let names = ["XS", "S", "M", L("L (normal)", "L (default)"), "XL", "XXL", "XXXL"]
        let index = TextSize.allCases.firstIndex(of: self)!
        return index < names.count ? names[index] : L("Accesibilidad \(index - 6)", "Accessibility \(index - 6)")
    }
}
