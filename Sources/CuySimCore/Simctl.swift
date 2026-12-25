import CoreGraphics
import Foundation

public struct Device: Identifiable, Hashable, Sendable {
    public let udid: String
    public let name: String
    public let runtime: String
    /// Modelo, como com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro.
    public let type: String?
    public let isBooted: Bool
    /// Carpeta con sus archivos.
    public var dataPath: String?
    public var id: String { udid }
}

public struct SimctlError: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Único punto de contacto con el Simulador. Solo usa `xcrun simctl`, que es la
/// interfaz pública de Apple: así no depende de la ventana de Simulator.app ni de Device Hub.
public enum Simctl {
    @discardableResult
    public static func run(_ arguments: [String], environment: [String: String] = [:], input: Data? = nil) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try runBlocking(arguments, environment, input) })
            }
        }
    }

    /// Ruta de simctl en el Xcode elegido. Llamarlo sin pasar por xcrun ahorra tiempo en cada captura.
    private static let path: String? = {
        let data = try? execute("/usr/bin/xcrun", ["-f", "simctl"])
        let path = String(decoding: data ?? Data(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return path.isEmpty ? nil : path
    }()

    /// Carpeta del Xcode elegido: simctl está en su usr/bin.
    static let developerDir: String? = path.map {
        URL(fileURLWithPath: $0).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path
    }

    /// Otro grupo de simuladores, para probar CuySim sin tocar los tuyos: `CUYSIM_DEVICE_SET=<carpeta>`.
    static let deviceSet: [String] = ProcessInfo.processInfo.environment["CUYSIM_DEVICE_SET"].map { ["--set", $0] } ?? []

    private static func runBlocking(_ arguments: [String], _ environment: [String: String], _ input: Data?) throws -> Data {
        let arguments = deviceSet + arguments
        if let path, FileManager.default.isExecutableFile(atPath: path) { return try execute(path, arguments, environment, input) }
        return try execute("/usr/bin/xcrun", ["simctl"] + arguments, environment, input)
    }

    private static func execute(_ executable: String, _ arguments: [String], _ environment: [String: String] = [:],
                                _ input: Data? = nil) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if !environment.isEmpty { process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 } }
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let entry = input == nil ? nil : Pipe()
        process.standardInput = entry ?? FileHandle.nullDevice
        try process.run()
        if let input, let entry {
            DispatchQueue.global().async {
                try? entry.fileHandleForWriting.write(contentsOf: input)
                try? entry.fileHandleForWriting.close()
            }
        }

        // Se leen a la vez: si uno de los dos tubos se llena, simctl se quedaría bloqueado.
        var errorData = Data()
        let group = DispatchGroup()
        DispatchQueue.global().async(group: group) {
            errorData = err.fileHandleForReading.readDataToEndOfFile()
        }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            let text = String(decoding: errorData, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw SimctlError(text.isEmpty ? "simctl: \(process.terminationStatus)" : text)
        }
        return data
    }

    public static func devices() async throws -> [Device] {
        try parseDevices(await run(["list", "devices", "available", "--json"]))
    }

    static func parseDevices(_ data: Data) throws -> [Device] {
        struct Listing: Decodable {
            struct Entry: Decodable { let udid: String; let name: String; let state: String; let deviceTypeIdentifier: String?; let dataPath: String? }
            let devices: [String: [Entry]]
        }
        return try JSONDecoder().decode(Listing.self, from: data).devices
            .flatMap { key, entries in
                entries.map {
                    Device(udid: $0.udid, name: $0.name, runtime: runtimeName(key), type: $0.deviceTypeIdentifier,
                           isBooted: $0.state == "Booted", dataPath: $0.dataPath)
                }
            }
            .sorted {
                if $0.isBooted != $1.isBooted { return $0.isBooted }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
    }

    /// "com.apple.CoreSimulator.SimRuntime.iOS-26-5" -> "iOS 26.5"
    static func runtimeName(_ identifier: String) -> String {
        let parts = (identifier.split(separator: ".").last ?? "").split(separator: "-")
        guard let system = parts.first else { return identifier }
        return "\(system) \(parts.dropFirst().joined(separator: "."))"
    }

    public static func boot(_ udid: String) async throws {
        try await run(["boot", udid])
        try await waitUntilReady(udid)
    }

    public static func waitUntilReady(_ udid: String) async throws {
        try await run(["bootstatus", udid])
    }

    /// Captura exacta, siempre derecha.
    /// - corners: las esquinas de la pantalla quedan transparentes. Si no, se ve lo que la app dibuja en ellas.
    public static func screenshot(_ udid: String, corners: Bool = true) async throws -> CGImage {
        async let orientation = orientation(udid)
        let image = try ImageFile.decode(await capture(udid, type: "png", mask: corners ? "alpha" : "ignored"))
        return try await orientation.upright(image)
    }

    /// Imagen rápida para la vista en vivo: JPEG y sin recortar las esquinas.
    public static func liveFrame(_ udid: String) async throws -> Data {
        try await capture(udid, type: "jpeg", mask: "ignored")
    }

    private static func capture(_ udid: String, type: String, mask: String) async throws -> Data {
        // La ayuda de simctl dice que «-» escribe en la salida estándar, pero en Xcode 26.5
        // crea un archivo llamado «-». Por eso se usa un archivo temporal.
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("cuysim-\(UUID().uuidString).\(type)")
        defer { try? FileManager.default.removeItem(at: file) }
        try await run(["io", udid, "screenshot", "--type=\(type)", "--mask=\(mask)", file.path])
        return try Data(contentsOf: file)
    }

    public static func setAppearance(_ udid: String, dark: Bool) async throws {
        try await run(["ui", udid, "appearance", dark ? "dark" : "light"])
    }

    public static func setLocation(_ udid: String, _ point: Coordinate) async throws {
        try await run(["location", udid, "set", point.simctl])
    }

    public static func startRoute(_ udid: String, _ points: [Coordinate], speed: Double) async throws {
        guard points.count >= 2 else { throw SimctlError(L("Una ruta necesita al menos dos puntos.", "A route needs at least two points.")) }
        guard speed > 0, speed.isFinite else { throw SimctlError(L("La velocidad debe ser mayor que cero.", "Speed must be greater than zero.")) }
        try await run(routeArguments(udid, points, speed: speed))
    }

    /// El «--» evita que simctl tome una latitud negativa por una opción.
    static func routeArguments(_ udid: String, _ points: [Coordinate], speed: Double) -> [String] {
        ["location", udid, "start", "--speed=\(speed)", "--"] + points.map(\.simctl)
    }

    public static func clearLocation(_ udid: String) async throws {
        try await run(["location", udid, "clear"])
    }
}

/// Grabación de video. simctl cierra el archivo al recibir SIGINT, nunca con terminate().
public final class Recorder: @unchecked Sendable {
    private let process = Process()
    private let errors = Pipe()
    private let lock = NSLock()
    private var log = ""
    private var started: TimeInterval?
    public let url: URL

    /// Momento de la primera imagen, en el reloj del sistema (`systemUptime`).
    public var startTime: TimeInterval? { lock.withLock { started } }

    public init(udid: String, url: URL) throws {
        self.url = url
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["simctl"] + Simctl.deviceSet + ["io", udid, "recordVideo", "--codec=h264", "--force", url.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        errors.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            let now = ProcessInfo.processInfo.systemUptime
            guard let self, !data.isEmpty else { handle.readabilityHandler = nil; return }
            lock.withLock {
                self.log += String(decoding: data, as: UTF8.self)
                // simctl lo escribe justo después de procesar la primera imagen.
                if self.started == nil, self.log.contains("Recording started") { self.started = now }
            }
        }
        try process.run()
    }

    /// Cierra el video sin esperar a la interfaz, para cuando la app se cierra.
    public func stopBlocking() {
        guard process.isRunning else { return }
        process.interrupt()
        process.waitUntilExit()
    }

    public func stop() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global().async { [self] in
                if process.isRunning { process.interrupt() }
                process.waitUntilExit()
                let text = lock.withLock { log }
                let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
                if size > 0 { continuation.resume() }
                else { continuation.resume(throwing: SimctlError(text.isEmpty ? L("La grabación quedó vacía.", "The recording is empty.") : text)) }
            }
        }
    }
}
