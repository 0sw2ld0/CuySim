import Foundation

/// Ajustes de accesibilidad que una app abierta nota al momento.
public enum AccessibilitySetting: String, CaseIterable, Sendable {
    case reduceMotion = "reduce-motion", reduceTransparency = "reduce-transparency", boldText = "bold-text"
    case buttonShapes = "button-shapes", differentiate = "differentiate-without-color", onOffLabels = "on-off-labels"
    /// La app lo sabe, pero el simulador no invierte la pantalla: ver `Look.inverted`.
    case invertColors = "invert-colors"

    /// Clave en com.apple.Accessibility.
    var key: String {
        switch self {
        case .reduceMotion: "ReduceMotionEnabled"
        case .reduceTransparency: "EnhancedBackgroundContrastEnabled"
        case .boldText: "EnhancedTextLegibilityEnabled"
        case .buttonShapes: "ButtonShapesEnabled"
        case .differentiate: "DifferentiateWithoutColor"
        case .onOffLabels: "IncreaseButtonLegibilityEnabled"
        case .invertColors: "InvertColorsEnabled"
        }
    }

    /// Avisos del sistema: el primero borra el valor que iOS recuerda y el segundo se lo cuenta a las apps.
    var notices: [String] {
        let (cache, status) = switch self {
        case .reduceMotion: ("reduce.motion", "reduce.motion.status")
        case .reduceTransparency: ("enhance.background.contrast", "enhance.background.contrast.status")
        case .boldText: ("enhance.text.legibility", "text.legibility.status")
        case .buttonShapes: ("button.shapes.enabled", "button.shapes")
        case .differentiate: ("differentiate.without.color", "differentiate.without.color.status")
        case .onOffLabels: ("increase.button.legibility", "increase.button.legibility")
        case .invertColors: ("invert.colors", "wob.status")
        }
        return ["com.apple.accessibility.cache.\(cache)", "com.apple.accessibility.\(status)"]
    }
}

/// Cómo abrir una app sin cambiar los ajustes del simulador. Vale hasta que la app se cierra.
public struct LaunchOptions: Equatable, Sendable {
    /// Textos inventados para encontrar fallos de diseño sin traducir nada.
    public enum Pseudolanguage: String, CaseIterable, Sendable { case double, rightToLeft = "rtl" }

    /// Código de idioma, como «ja» o «pt-BR».
    public var language: String?
    public var pseudolanguage: Pseudolanguage?
    /// Como «Asia/Tokyo».
    public var timeZone: String?

    public init(language: String? = nil, pseudolanguage: Pseudolanguage? = nil, timeZone: String? = nil) {
        self.language = language
        self.pseudolanguage = pseudolanguage
        self.timeZone = timeZone
    }

    var arguments: [String] {
        var list: [String] = []
        if let language { list += ["-AppleLanguages", "(\"\(language)\")", "-AppleLocale", Self.locale(language)] }
        switch pseudolanguage {
        case .double: list += ["-NSDoubleLocalizedStrings", "YES"]
        case .rightToLeft: list += ["-AppleTextDirection", "YES", "-NSForceRightToLeftWritingDirection", "YES"]
        case nil: break
        }
        return list
    }

    /// simctl pasa a la app las variables que empiezan así.
    var environment: [String: String] { timeZone.map { ["SIMCTL_CHILD_TZ": $0] } ?? [:] }

    /// Las fechas y los números siguen al idioma: «ja» usa los de Japón.
    static func locale(_ language: String) -> String {
        let full = Locale.Language(identifier: Locale.Language(identifier: language).maximalIdentifier)
        guard let code = full.languageCode?.identifier, let region = full.region?.identifier else {
            return language.replacingOccurrences(of: "-", with: "_")
        }
        return "\(code)_\(region)"
    }

    func validated() throws -> LaunchOptions {
        if let language, language.range(of: "^[A-Za-z]{2,3}([-_][A-Za-z0-9]{2,8})*$", options: .regularExpression) == nil {
            throw SimctlError(L("«\(language)» no es un código de idioma, como ja o pt-BR.",
                                "“\(language)” isn’t a language code, like ja or pt-BR."))
        }
        // Con una zona desconocida iOS usaría UTC sin avisar.
        if let timeZone, TimeZone(identifier: timeZone) == nil {
            throw SimctlError(L("«\(timeZone)» no es una zona horaria, como Asia/Tokyo.",
                                "“\(timeZone)” isn’t a time zone, like Asia/Tokyo."))
        }
        return self
    }
}

extension Simctl {
    private static let accessibilityDomain = "com.apple.Accessibility"
    private static let slowAnimations = "com.apple.UIKit.SimulatorSlowMotionAnimationState"

    /// Los que están activos.
    public static func accessibility(_ udid: String) async throws -> Set<AccessibilitySetting> {
        try parseAccessibility(await run(["spawn", udid, "defaults", "export", accessibilityDomain, "-"]))
    }

    static func parseAccessibility(_ data: Data) throws -> Set<AccessibilitySetting> {
        let values = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] ?? [:]
        return Set(AccessibilitySetting.allCases.filter { (values[$0.key] as? NSNumber)?.boolValue == true })
    }

    public static func setAccessibility(_ udid: String, _ setting: AccessibilitySetting, _ enabled: Bool) async throws {
        try await run(["spawn", udid, "defaults", "write", accessibilityDomain, setting.key, "-bool", enabled ? "true" : "false"])
        try await run(["spawn", udid, "notifyutil"] + setting.notices.flatMap { ["-p", $0] })
    }

    /// Las mismas animaciones lentas que el menú Debug del Simulador: duran unas 10 veces más.
    public static func hasSlowAnimations(_ udid: String) async throws -> Bool {
        String(decoding: try await run(["spawn", udid, "notifyutil", "-g", slowAnimations]), as: UTF8.self)
            .split(whereSeparator: \.isWhitespace).last == "1"
    }

    public static func setSlowAnimations(_ udid: String, _ enabled: Bool) async throws {
        try await run(["spawn", udid, "notifyutil", "-s", slowAnimations, enabled ? "1" : "0", "-p", slowAnimations])
    }

    public static func relaunch(_ udid: String, _ bundleID: String, _ options: LaunchOptions) async throws {
        let options = try options.validated()
        _ = try await container(udid, bundleID, "app")
        try await run(["launch", "--terminate-running-process", udid, bundleID] + options.arguments, environment: options.environment)
    }

    /// Carpeta donde la app guarda sus archivos, en este Mac.
    public static func dataFolder(_ udid: String, _ bundleID: String) async throws -> URL {
        try await container(udid, bundleID, "data")
    }

    /// Idiomas a los que está traducida la app.
    public static func languages(_ udid: String, _ bundleID: String) async throws -> [String] {
        let app = try await container(udid, bundleID, "app")
        return try FileManager.default.contentsOfDirectory(atPath: app.path)
            .filter { $0.hasSuffix(".lproj") && $0 != "Base.lproj" }
            .map { String($0.dropLast(6)) }
            .sorted()
    }

    /// Borra la app y todos sus datos.
    public static func uninstall(_ udid: String, _ bundleID: String) async throws {
        // simctl no avisa si la app no estaba.
        _ = try await container(udid, bundleID, "app")
        try await run(["uninstall", udid, bundleID])
    }

    private static func container(_ udid: String, _ bundleID: String, _ kind: String) async throws -> URL {
        guard let data = try? await run(["get_app_container", udid, bundleID, kind]) else {
            throw SimctlError(L("La app \(bundleID) no está instalada en este simulador.",
                                "The app \(bundleID) isn’t installed on this simulator."))
        }
        return URL(fileURLWithPath: String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
