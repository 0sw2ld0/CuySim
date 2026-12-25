import CuySimCore
import SwiftUI

/// Idioma con el que se reabre la app.
enum LaunchLanguage: Hashable {
    case simulator, code(String), pseudo(LaunchOptions.Pseudolanguage)
}

extension AppModel {
    /// Se llama cada pocos segundos: estos ajustes también se cambian desde el simulador.
    func refreshTools(_ id: String) async {
        let version = toolsVersion
        guard let on = try? await Simctl.accessibility(id), let slow = try? await Simctl.hasSlowAnimations(id),
              // Si cambiaste algo mientras se leía, la lectura ya es vieja.
              selectedID == id, version == toolsVersion else { return }
        if on != accessibility { accessibility = on }
        if slow != slowAnimations { slowAnimations = slow }
    }

    private func change(_ action: @escaping (String) async throws -> Void) {
        toolsVersion += 1
        perform { id in
            defer { self.toolsVersion += 1 }
            try await action(id)
        }
    }

    func setAccessibility(_ setting: AccessibilitySetting, _ enabled: Bool) {
        if enabled { accessibility.insert(setting) } else { accessibility.remove(setting) }
        change { try await Simctl.setAccessibility($0, setting, enabled) }
    }

    func setSlowAnimations(_ enabled: Bool) {
        slowAnimations = enabled
        change { try await Simctl.setSlowAnimations($0, enabled) }
    }

    func relaunchApp() {
        guard let app = targetApp else { return }
        var options = LaunchOptions(timeZone: launchTimeZone)
        switch launchLanguage {
        case .simulator: break
        case .code(let code): options.language = code
        case .pseudo(let pseudo): options.pseudolanguage = pseudo
        }
        let chosen = options
        act(L("\(app.name) reabierta", "\(app.name) reopened")) { try await Simctl.relaunch($0, app.bundleID, chosen) }
    }

    func refreshLanguages() async {
        guard let id = selectedID, let app = targetApp else { return appLanguages = [] }
        let found = (try? await Simctl.languages(id, app.bundleID)) ?? []
        if selectedID == id, targetID == app.bundleID, found != appLanguages { appLanguages = found }
    }

    func showDataFolder() {
        guard let app = targetApp else { return }
        perform { NSWorkspace.shared.open(try await Simctl.dataFolder($0, app.bundleID)) }
    }

    func uninstall(_ app: InstalledApp) {
        act(L("\(app.app.name) desinstalada", "\(app.app.name) uninstalled")) { _ in
            try await Simctl.uninstall(app.device.udid, app.app.bundleID)
            await self.refreshApps()
        }
    }
}

/// La app y su simulador se fijan al pedir la confirmación: no cambian aunque elijas otros.
struct InstalledApp { let app: SimApp; let device: Device }

struct RelaunchSection: View {
    @Environment(AppModel.self) private var model

    private static let common = ["en", "es", "pt-BR", "fr", "de", "it", "ja", "ko", "zh-Hans", "ar"]
    private static let zones = ["UTC", "America/Los_Angeles", "America/New_York", "America/Lima", "America/Sao_Paulo",
                                "Europe/London", "Europe/Madrid", "Asia/Kolkata", "Asia/Tokyo", "Pacific/Auckland"]

    var body: some View {
        @Bindable var model = model
        Section {
            Picker(L("Idioma", "Language"), selection: $model.launchLanguage) {
                Text(L("El del simulador", "Same as simulator")).tag(LaunchLanguage.simulator)
                if !model.appLanguages.isEmpty {
                    Section(L("Traducidos en la app", "Translated in the app")) { languages(model.appLanguages) }
                }
                Section(model.appLanguages.isEmpty ? "" : L("Otros", "Others")) {
                    languages(others)
                }
                Section(L("Para encontrar fallos", "To find problems")) {
                    Text(L("Textos el doble de largos", "Double-length text")).tag(LaunchLanguage.pseudo(.double))
                    Text(L("De derecha a izquierda", "Right to left")).tag(LaunchLanguage.pseudo(.rightToLeft))
                }
            }
            Picker(L("Zona horaria", "Time zone"), selection: $model.launchTimeZone) {
                Text(L("La del simulador", "Same as simulator")).tag(String?.none)
                Divider()
                ForEach(Self.zones, id: \.self) { Text(Self.name(zone: $0)).tag(Optional($0)) }
            }
            Button(L("Reabrir así", "Reopen This Way")) { model.relaunchApp() }
        } header: { Text(L("Abrir en otro idioma u hora", "Open in Another Language or Time")) } footer: {
            Text(L("Vale hasta que cierres la app. No cambia los ajustes del simulador.",
                   "It lasts until you close the app. The simulator’s settings don’t change."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .disabled(model.targetApp == nil)
        .task(id: "\(model.selectedID ?? "") \(model.targetID ?? "")") { await model.refreshLanguages() }
    }

    /// El elegido siempre está, aunque al cambiar de app deje de aparecer entre los traducidos.
    private var others: [String] {
        var list = Self.common.filter { !model.appLanguages.contains($0) }
        if case .code(let code) = model.launchLanguage, !list.contains(code), !model.appLanguages.contains(code) { list.append(code) }
        return list
    }

    private func languages(_ codes: [String]) -> some View {
        ForEach(codes, id: \.self) { code in
            Text(Self.name(language: code)).tag(LaunchLanguage.code(code))
        }
    }

    private static func name(language code: String) -> String {
        guard let name = Locale(identifier: L("es", "en")).localizedString(forIdentifier: code) else { return code }
        return name.prefix(1).localizedUppercase + name.dropFirst()
    }

    private static func name(zone: String) -> String {
        guard let city = zone.split(separator: "/").last, zone != "UTC" else { return zone }
        return ["Los_Angeles": L("Los Ángeles", "Los Angeles"), "New_York": L("Nueva York", "New York"),
                "London": L("Londres", "London"), "Tokyo": L("Tokio", "Tokyo"),
                "Kolkata": L("Calcuta", "Kolkata")][String(city)] ?? city.replacingOccurrences(of: "_", with: " ")
    }
}

struct AccessibilityToggles: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ForEach(AccessibilitySetting.allCases, id: \.self) { setting in
            Toggle(setting.label, isOn: Binding(
                get: { model.accessibility.contains(setting) }, set: { model.setAccessibility(setting, $0) }))
        }
    }
}

private extension AccessibilitySetting {
    var label: String {
        switch self {
        case .reduceMotion: L("Reducir movimiento", "Reduce motion")
        case .reduceTransparency: L("Reducir transparencia", "Reduce transparency")
        case .boldText: L("Texto en negrita", "Bold text")
        case .buttonShapes: L("Formas de los botones", "Button shapes")
        case .differentiate: L("Diferenciar sin color", "Differentiate without color")
        case .onOffLabels: L("Etiquetas en los interruptores", "On/off labels")
        case .invertColors: L("Invertir colores", "Invert colors")
        }
    }
}
