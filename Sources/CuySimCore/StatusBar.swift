import Foundation

/// Lo que muestra la barra de estado. Los valores de fábrica son los de la barra limpia.
public struct StatusBar: Codable, Equatable, Sendable {
    public enum Network: String, Codable, CaseIterable, Sendable {
        case wifi, g3 = "3g", g4 = "4g", lte, lteA = "lte-a", ltePlus = "lte+"
        case g5 = "5g", g5Plus = "5g+", g5UWB = "5g-uwb", g5UC = "5g-uc", hide
    }
    public enum Wifi: String, Codable, CaseIterable, Sendable {
        case three = "3", two = "2", one = "1", zero = "0", searching, failed
    }
    public enum Signal: String, Codable, CaseIterable, Sendable {
        case four = "4", three = "3", two = "2", one = "1", zero = "0", searching, failed, none
    }
    public enum Battery: String, Codable, CaseIterable, Sendable { case discharging, charging, charged }

    public var time = "9:41"
    public var network = Network.wifi
    /// Solo cuenta si la red es Wi-Fi.
    public var wifi = Wifi.three
    public var signal = Signal.four
    /// Vacío: el nombre que ponga el simulador.
    public var carrier = ""
    public var battery = Battery.discharging
    public var batteryLevel = 100

    public init() {}

    func arguments() throws -> [String] {
        let time = time.trimmingCharacters(in: .whitespaces)
        guard time.wholeMatch(of: #/([01]?[0-9]|2[0-3]):[0-5][0-9]/#) != nil else {
            throw SimctlError(L("Escribe la hora así: 9:41 o 14:05.", "Write the time like this: 9:41 or 14:05."))
        }
        guard (0...100).contains(batteryLevel) else {
            throw SimctlError(L("La batería va de 0 a 100.", "Battery goes from 0 to 100."))
        }
        var result = ["--time", time, "--dataNetwork", network.rawValue]
        // Con el Wi-Fi activo, iOS dibuja su icono y nunca «5G» o «LTE».
        if network == .wifi {
            result += Int(wifi.rawValue) == nil ? ["--wifiMode", wifi.rawValue]
                                                : ["--wifiMode", "active", "--wifiBars", wifi.rawValue]
        }
        switch signal {
        case .none: result += ["--cellularMode", "notSupported"]
        case .searching, .failed: result += ["--cellularMode", signal.rawValue]
        default: result += ["--cellularMode", "active", "--cellularBars", signal.rawValue]
        }
        if !carrier.isEmpty { result += ["--operatorName", carrier] }
        return result + ["--batteryState", battery.rawValue, "--batteryLevel", "\(batteryLevel)"]
    }
}

extension Simctl {
    /// Con `nil`, la barra vuelve a la normalidad.
    public static func setStatusBar(_ udid: String, _ bar: StatusBar?) async throws {
        let arguments = try bar?.arguments()
        // simctl suma los cambios: sin limpiar antes, quedarían restos de la barra anterior.
        try await run(["status_bar", udid, "clear"])
        if let arguments { try await run(["status_bar", udid, "override"] + arguments) }
    }

    public static func hasStatusBarOverride(_ udid: String) async throws -> Bool {
        isOverridden(String(decoding: try await run(["status_bar", udid, "list"]), as: UTF8.self))
    }

    /// Tras el título y su subrayado hay una línea por cada cambio.
    static func isOverridden(_ list: String) -> Bool {
        list.split(separator: "\n").contains { $0.contains(": ") }
    }

    /// Borra el llavero de todo el simulador. No se puede deshacer ni limitar a una app.
    public static func resetKeychain(_ udid: String) async throws {
        try await run(["keychain", udid, "reset"])
    }
}
