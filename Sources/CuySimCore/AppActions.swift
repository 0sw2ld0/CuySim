import Foundation

public struct SimApp: Identifiable, Hashable, Sendable {
    public let bundleID: String
    public let name: String
    public var id: String { bundleID }
}

/// Los permisos que simctl sabe cambiar. No incluye la cámara ni las notificaciones.
public enum Permission: String, CaseIterable, Sendable {
    case all, calendar, contacts, contactsLimited = "contacts-limited", location, locationAlways = "location-always"
    case photos, photosAdd = "photos-add", mediaLibrary = "media-library", microphone, motion, reminders, siri

    public enum Action: String, CaseIterable, Sendable { case grant, revoke, reset }
}

/// Tamaños de texto de iOS, de menor a mayor.
public enum TextSize: String, CaseIterable, Sendable {
    case extraSmall = "extra-small", small, medium, large
    case extraLarge = "extra-large", extraExtraLarge = "extra-extra-large", extraExtraExtraLarge = "extra-extra-extra-large"
    case accessibilityMedium = "accessibility-medium", accessibilityLarge = "accessibility-large"
    case accessibilityExtraLarge = "accessibility-extra-large"
    case accessibilityExtraExtraLarge = "accessibility-extra-extra-large"
    case accessibilityExtraExtraExtraLarge = "accessibility-extra-extra-extra-large"
}

public enum Push {
    static let limit = 4096

    public static func payload(title: String, body: String) throws -> Data {
        var alert = ["body": body]
        if !title.isEmpty { alert["title"] = title }
        let aps: [String: Any] = ["alert": alert, "sound": "default"]
        return try validated(JSONSerialization.data(withJSONObject: ["aps": aps], options: [.prettyPrinted, .sortedKeys]))
    }

    /// Comprueba lo mismo que simctl, pero con un mensaje que se entiende.
    public static func validated(_ data: Data) throws -> Data {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SimctlError(L("El contenido no es un JSON válido.", "The payload isn’t valid JSON."))
        }
        guard object["aps"] is [String: Any] else {
            throw SimctlError(L("Falta la clave «aps» en el JSON.", "The JSON is missing the “aps” key."))
        }
        guard data.count <= limit else {
            throw SimctlError(L("El contenido pasa de 4096 bytes, el máximo que admite Apple.",
                                "The payload is over 4096 bytes, the most Apple allows."))
        }
        return data
    }
}

extension Simctl {
    /// Apps instaladas por ti, sin las del sistema ni las que ejecutan pruebas.
    public static func apps(_ udid: String) async throws -> [SimApp] {
        try parseApps(await run(["listapps", udid]))
    }

    static func parseApps(_ data: Data) throws -> [SimApp] {
        guard let list = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: [String: Any]] else {
            throw SimctlError(L("No se pudo leer la lista de apps.", "The app list could not be read."))
        }
        return list.compactMap { id, info in
            guard info["ApplicationType"] as? String == "User", !id.hasSuffix(".xctrunner") else { return nil }
            let name = info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? id
            return SimApp(bundleID: id, name: name)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public static func launch(_ udid: String, _ bundleID: String) async throws {
        try await run(["launch", udid, bundleID])
    }

    public static func terminate(_ udid: String, _ bundleID: String) async throws {
        try await run(["terminate", udid, bundleID])
    }

    public static func push(_ udid: String, _ bundleID: String, payload: Data) async throws {
        // simctl da por enviada una notificación aunque la app no exista.
        guard (try? await run(["get_app_container", udid, bundleID])) != nil else {
            throw SimctlError(L("La app \(bundleID) no está instalada en este simulador.",
                                "The app \(bundleID) isn’t installed on this simulator."))
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("cuysim-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Push.validated(payload).write(to: file)
        try await run(["push", udid, bundleID, file.path])
    }

    public static func open(_ udid: String, link: String) async throws {
        guard let url = URL(string: link), url.scheme?.isEmpty == false else {
            throw SimctlError(L("El enlace debe empezar por un esquema, como miapp:// o https://.",
                                "The link needs a scheme, like myapp:// or https://."))
        }
        do { try await run(["openurl", udid, url.absoluteString]) } catch {
            // simctl responde con un error interno que no dice nada.
            guard error.localizedDescription.contains("LSApplicationWorkspaceErrorDomain error 115") else { throw error }
            throw SimctlError(L("Ninguna app del simulador abre enlaces «\(url.scheme ?? "")».",
                                "No app in the simulator opens “\(url.scheme ?? "")” links."))
        }
    }

    public static func setPermission(_ udid: String, _ bundleID: String, _ permission: Permission,
                                     _ action: Permission.Action) async throws {
        try await run(["privacy", udid, action.rawValue, permission.rawValue, bundleID])
    }

    public static func textSize(_ udid: String) async throws -> TextSize? {
        TextSize(rawValue: try await option(udid, "content_size"))
    }

    public static func setTextSize(_ udid: String, _ size: TextSize) async throws {
        try await run(["ui", udid, "content_size", size.rawValue])
    }

    /// `nil` si el simulador no sabe decirlo.
    public static func isDark(_ udid: String) async throws -> Bool? {
        ["dark": true, "light": false][try await option(udid, "appearance")]
    }

    public static func increasesContrast(_ udid: String) async throws -> Bool {
        try await option(udid, "increase_contrast") == "enabled"
    }

    public static func setIncreasesContrast(_ udid: String, _ enabled: Bool) async throws {
        try await run(["ui", udid, "increase_contrast", enabled ? "enabled" : "disabled"])
    }

    private static func option(_ udid: String, _ name: String) async throws -> String {
        String(decoding: try await run(["ui", udid, name]), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func addMedia(_ udid: String, _ files: [URL]) async throws {
        guard !files.isEmpty else { return }
        try await run(["addmedia", udid] + files.map(\.path))
    }
}
