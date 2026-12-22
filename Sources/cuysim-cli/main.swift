import CuySimCore
import Foundation

let help = """
cuysim: capturas, comparación y ubicación para el simulador de iOS

  cuysim list
  cuysim screenshot <archivo.png> [--frame transparent|white|black|gradient]
  cuysim compare <diseño.png> [--output <dif.png>] [--max <porcentaje>] [--ignore-top <porcentaje>]
  cuysim location set <lat,lon>
  cuysim location route <ruta.gpx> [--speed <m/s>]
  cuysim location clear

  cuysim apps
  cuysim push <app> <archivo.json>
  cuysim open <enlace>
  cuysim permission <grant|revoke|reset> <permiso> <app>
  cuysim text-size [<tamaño>]

  cuysim live [--seconds <s>] [--mode simctl]   Mide la fluidez de la vista en vivo

  --device <UDID>   Simulador que se usa. Por defecto, el primero encendido.

<app> es el identificador que muestra cuysim apps, como com.ejemplo.miapp.
compare termina con código 2 si la diferencia supera --max (por defecto, 1).
"""

@MainActor final class Counter { var frames = 0, errors = 0 }

struct Arguments {
    var positional: [String] = []
    var options: [String: String] = [:]

    init(_ raw: [String]) throws {
        let known: Set = ["frame", "output", "max", "ignore-top", "speed", "device", "seconds", "mode"]
        var index = 0
        while index < raw.count {
            if raw[index].hasPrefix("--") {
                let name = String(raw[index].dropFirst(2))
                guard known.contains(name) else { throw SimctlError("Opción desconocida: --\(name)") }
                guard index + 1 < raw.count else { throw SimctlError("Falta el valor de --\(name)") }
                options[name] = raw[index + 1]
                index += 2
            } else {
                positional.append(raw[index])
                index += 1
            }
        }
    }

    func at(_ index: Int, _ name: String) throws -> String {
        guard positional.indices.contains(index) else { throw SimctlError("Falta \(name). Usa: cuysim help") }
        return positional[index]
    }

    func number(_ name: String, default value: Double) throws -> Double {
        guard let text = options[name] else { return value }
        guard let number = Double(text), number.isFinite, number >= 0 else {
            throw SimctlError("--\(name) debe ser un número positivo")
        }
        return number
    }
}

func file(_ path: String) -> URL { URL(fileURLWithPath: (path as NSString).expandingTildeInPath) }

func run() async throws -> Int32 {
    let args = try Arguments(Array(CommandLine.arguments.dropFirst()))
    let command = args.positional.first ?? "help"
    if command == "help" { print(help); return 0 }
    let devices = try await Simctl.devices()
    if command == "list" {
        for d in devices { print("\(d.isBooted ? "●" : "○") \(d.udid)  \(d.name)  \(d.runtime)") }
        return 0
    }
    guard let device = args.options["device"].map({ id in devices.first { $0.udid == id } })
            ?? devices.first(where: \.isBooted) else {
        throw SimctlError("No hay ningún simulador encendido con ese identificador")
    }
    let udid = device.udid

    switch command {
    case "screenshot":
        let output = try args.at(1, "el archivo de salida")
        var image = try await Simctl.screenshot(udid)
        if let name = args.options["frame"] {
            guard let background = FrameBackground(rawValue: name) else { throw SimctlError("Marco desconocido: \(name)") }
            image = try Frame.render(image, background: background)
        }
        try ImageFile.png(image).write(to: file(output))
        print(output)
    case "apps":
        for app in try await Simctl.apps(udid) { print("\(app.bundleID)  \(app.name)") }
    case "push":
        let payload = try Data(contentsOf: file(args.at(2, "el archivo JSON")))
        try await Simctl.push(udid, args.at(1, "la app"), payload: payload)
    case "open": try await Simctl.open(udid, link: args.at(1, "el enlace"))
    case "permission":
        guard let action = Permission.Action(rawValue: try args.at(1, "grant, revoke o reset")) else {
            throw SimctlError("Usa grant, revoke o reset")
        }
        guard let permission = Permission(rawValue: try args.at(2, "el permiso")) else {
            throw SimctlError("Permisos: " + Permission.allCases.map(\.rawValue).joined(separator: ", "))
        }
        try await Simctl.setPermission(udid, args.at(3, "la app"), permission, action)
    case "text-size":
        guard args.positional.count > 1 else {
            print(try await Simctl.textSize(udid)?.rawValue ?? "desconocido")
            break
        }
        guard let size = TextSize(rawValue: args.positional[1]) else {
            throw SimctlError("Tamaños: " + TextSize.allCases.map(\.rawValue).joined(separator: ", "))
        }
        try await Simctl.setTextSize(udid, size)
    case "live":
        // Diagnóstico de la vista en vivo: imágenes distintas y capturas por segundo.
        let seconds = try args.number("seconds", default: 5)
        let feed = args.options["mode"] == "simctl" ? await LiveFeed(screen: { _ in nil }) : await LiveFeed()
        let counter = await Counter()
        let task = Task {
            await feed.run(device: { udid }, pace: { .visible },
                           onFrame: { _, _ in counter.frames += 1 }, onError: { _, _ in counter.errors += 1 })
        }
        try await Task.sleep(for: .seconds(seconds))
        task.cancel()
        let (frames, errors, direct) = await (counter.frames, counter.errors, feed.isDirect)
        print(String(format: "%.1f imágenes/s, %d errores, vía %@", Double(frames) / seconds, errors,
                     direct ? "directa" : "simctl"))
    case "compare":
        let design = try ImageFile.decode(Data(contentsOf: file(args.at(1, "el diseño"))))
        let limit = try args.number("max", default: 1)
        let result = try await Compare.run(Simctl.screenshot(udid), design: design,
                                           ignoreTop: args.number("ignore-top", default: 0) / 100)
        if let output = args.options["output"] { try ImageFile.png(result.image).write(to: file(output)) }
        print(String(format: "%.2f %%", result.changed * 100))
        return result.changed * 100 > limit ? 2 : 0
    case "location":
        switch try args.at(1, "set, route o clear") {
        case "set":
            guard let point = Coordinate(try args.at(2, "lat,lon")) else { throw SimctlError("Coordenada no válida") }
            try await Simctl.setLocation(udid, point)
        case "route":
            let points = try GPX.parse(Data(contentsOf: file(args.at(2, "el archivo GPX"))))
            try await Simctl.startRoute(udid, points, speed: args.number("speed", default: 1.4))
        case "clear": try await Simctl.clearLocation(udid)
        default: throw SimctlError("Usa set, route o clear")
        }
    default:
        throw SimctlError("Orden desconocida: \(command). Usa: cuysim help")
    }
    return 0
}

do { exit(try await run()) } catch {
    FileHandle.standardError.write(Data("cuysim: \(error.localizedDescription)\n".utf8))
    exit(1)
}
