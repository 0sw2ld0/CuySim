import CuySimCore
import Foundation

let help = """
cuysim: capturas, comparación y ubicación para el simulador de iOS

  cuysim list
  cuysim screenshot <archivo.png> [--frame transparent|white|black|gradient]
  cuysim compare <diseño.png> [--output <dif.png>] [--max <porcentaje>] [--ignore-top <porcentaje>]
  cuysim tap <x> <y> [--hold <s>]
  cuysim swipe <x1> <y1> <x2> <y2> [--seconds 0.3]
  cuysim swipe up|down|left|right          Hacia dónde va el dedo
  cuysim pinch <escala> [<x> <y>]          2 acerca al doble; 0.5 aleja a la mitad
  cuysim type <texto>                      Escribe en el campo que tenga el cursor
  cuysim press home|lock|return|delete|tab|escape|space|up|down|left|right
                    --unit points|pixels|percent   En qué van las coordenadas. Por defecto, points

  cuysim location set <lat,lon>
  cuysim location route <ruta.gpx> [--speed <m/s>]
  cuysim location clear

  cuysim apps
  cuysim push <app> <archivo.json>
  cuysim open <enlace>
  cuysim permission <grant|revoke|reset> <permiso> <app>
  cuysim text-size [<tamaño>]
  cuysim launch <app> [--language ja] [--timezone Asia/Tokyo] [--pseudo double|rtl]
                    Reabre la app así, sin cambiar los ajustes del simulador
  cuysim folder <app>           Carpeta donde la app guarda sus archivos
  cuysim uninstall <app> --yes  Borra la app y todos sus datos. No se puede deshacer
  cuysim accessibility [<ajuste> on|off]
  cuysim slow-animations [on|off]

  cuysim defaults list <app> [--group <grupo>]
  cuysim defaults get <app> <clave>
  cuysim defaults set <app> <clave> <tipo> <valor>
  cuysim defaults delete <app> <clave>
                    Tipos: string, integer, real, boolean, date, data, array, dictionary

  cuysim status-bar clean | clear
  cuysim status-bar set [--time 9:41] [--battery 80] [--battery-state charging] [--network 5g]
                        [--wifi 0-3] [--signal 0-4] [--operator <nombre>]
  cuysim keychain reset --yes   Borra el llavero de TODO el simulador. No se puede deshacer

  cuysim video trim <video> --output <nuevo.mp4> [--start <s>] [--end <s>]
  cuysim video gif <video> --output <nuevo.gif> [--start <s>] [--end <s>] [--fps 15] [--width 480]

  cuysim live [--seconds <s>] [--mode simctl]   Mide la fluidez de la vista en vivo

  --device <UDID>   Simulador que se usa. Por defecto, el primero encendido.

<app> es el identificador que muestra cuysim apps, como com.ejemplo.miapp.
Las coordenadas cuentan desde arriba a la izquierda, como en cuysim screenshot sin marco.
type usa el portapapeles del simulador: reemplaza lo que hubiera.
Lo que no indiques en status-bar set queda como en la barra limpia.
Tras «--», nada se toma por una opción: cuysim defaults set <app> <clave> string -- --texto
compare termina con código 2 si la diferencia supera --max (por defecto, 1).
"""

@MainActor final class Counter { var frames = 0, errors = 0 }

struct Arguments {
    var positional: [String] = []
    var options: [String: String] = [:]
    var confirmed = false

    init(_ raw: [String]) throws {
        let known: Set = ["frame", "output", "max", "ignore-top", "speed", "device", "seconds", "mode", "group",
                          "time", "battery", "battery-state", "network", "wifi", "signal", "operator",
                          "start", "end", "fps", "width", "language", "timezone", "pseudo", "hold", "unit"]
        var index = 0
        while index < raw.count {
            if raw[index] == "--" {
                positional += raw[(index + 1)...]
                break
            } else if raw[index] == "--yes" {
                confirmed = true
                index += 1
            } else if raw[index].hasPrefix("--") {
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

    func onOff(_ index: Int) throws -> Bool {
        switch try at(index, "on u off") {
        case "on": true
        case "off": false
        default: throw SimctlError("Usa on u off")
        }
    }

    func number(_ name: String, default value: Double) throws -> Double {
        guard let text = options[name] else { return value }
        guard let number = Double(text), number.isFinite, number >= 0 else {
            throw SimctlError("--\(name) debe ser un número positivo")
        }
        return number
    }
}

/// Una de las opciones de un enum, o la lista de las que valen.
func choice<T: RawRepresentable & CaseIterable>(_ args: Arguments, _ name: String, _ value: inout T) throws where T.RawValue == String {
    guard let text = args.options[name] else { return }
    guard let found = T(rawValue: text) else {
        throw SimctlError("--\(name): " + T.allCases.map(\.rawValue).joined(separator: ", "))
    }
    value = found
}

func file(_ path: String) -> URL { URL(fileURLWithPath: (path as NSString).expandingTildeInPath) }

func run() async throws -> Int32 {
    let args = try Arguments(Array(CommandLine.arguments.dropFirst()))
    let command = args.positional.first ?? "help"
    if command == "help" { print(help); return 0 }
    if command == "video" { try await video(args); return 0 }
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
    case "tap", "swipe", "pinch", "type", "press": try await touch(command, args, device)
    case "launch":
        var options = LaunchOptions(language: args.options["language"], timeZone: args.options["timezone"])
        if let text = args.options["pseudo"] {
            guard let pseudo = LaunchOptions.Pseudolanguage(rawValue: text) else { throw SimctlError("--pseudo admite double o rtl") }
            options.pseudolanguage = pseudo
        }
        try await Simctl.relaunch(udid, args.at(1, "la app"), options)
    case "folder": print(try await Simctl.dataFolder(udid, args.at(1, "la app")).path)
    case "uninstall":
        let app = try args.at(1, "la app")
        guard args.confirmed else {
            throw SimctlError("Esto borra \(app) de «\(device.name)» (\(udid)) con todos sus datos y no se puede deshacer. "
                              + "Si estás de acuerdo, repite la orden con --yes")
        }
        try await Simctl.uninstall(udid, app)
        print("\(app) desinstalada de «\(device.name)»")
    case "accessibility":
        guard args.positional.count > 1 else {
            let active = try await Simctl.accessibility(udid)
            for setting in AccessibilitySetting.allCases { print("\(active.contains(setting) ? "on " : "off")  \(setting.rawValue)") }
            break
        }
        guard let setting = AccessibilitySetting(rawValue: args.positional[1]) else {
            throw SimctlError("Ajustes: " + AccessibilitySetting.allCases.map(\.rawValue).joined(separator: ", "))
        }
        try await Simctl.setAccessibility(udid, setting, args.onOff(2))
    case "slow-animations":
        guard args.positional.count > 1 else {
            print(try await Simctl.hasSlowAnimations(udid) ? "on" : "off")
            break
        }
        try await Simctl.setSlowAnimations(udid, args.onOff(1))
    case "defaults": try await defaults(args, udid)
    case "status-bar":
        switch try args.at(1, "clean, clear o set") {
        case "clean": try await Simctl.setStatusBar(udid, StatusBar())
        case "clear": try await Simctl.setStatusBar(udid, nil)
        case "set":
            var bar = StatusBar()
            bar.time = args.options["time"] ?? bar.time
            bar.carrier = args.options["operator"] ?? bar.carrier
            if let text = args.options["battery"] {
                guard let level = Int(text) else { throw SimctlError("--battery debe ser un número entero") }
                bar.batteryLevel = level
            }
            try choice(args, "battery-state", &bar.battery)
            try choice(args, "network", &bar.network)
            try choice(args, "wifi", &bar.wifi)
            try choice(args, "signal", &bar.signal)
            guard args.options["wifi"] == nil || bar.network == .wifi else {
                throw SimctlError("--wifi solo se ve con --network wifi")
            }
            try await Simctl.setStatusBar(udid, bar)
        default: throw SimctlError("Usa clean, clear o set")
        }
    case "keychain":
        guard try args.at(1, "reset") == "reset" else { throw SimctlError("Usa: cuysim keychain reset --yes") }
        guard args.confirmed else {
            throw SimctlError("Esto borra el llavero de todas las apps de «\(device.name)» (\(udid)) y no se puede deshacer. "
                              + "Si estás de acuerdo, repite la orden con --yes")
        }
        try await Simctl.resetKeychain(udid)
        print("Llavero de «\(device.name)» borrado")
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

func defaults(_ args: Arguments, _ udid: String) async throws {
    let action = try args.at(1, "list, get, set o delete"), app = try args.at(2, "la app")
    let domains = try await Simctl.defaultsDomains(udid, app)
    let group = args.options["group"]
    guard let domain = domains.first(where: { group == nil ? !$0.isGroup : $0.isGroup && $0.name == group }) else {
        let names = domains.filter(\.isGroup).map(\.name)
        throw SimctlError(names.isEmpty ? "La app no comparte ningún grupo" : "Grupos: " + names.joined(separator: ", "))
    }
    switch action {
    case "list":
        for entry in try await Simctl.defaults(udid, domain) { print("\(entry.key)  \(entry.type.rawValue)  \(entry.summary)") }
    case "get":
        let key = try args.at(3, "la clave")
        guard let entry = try await Simctl.defaults(udid, domain).first(where: { $0.key == key }) else {
            throw SimctlError("La clave «\(key)» no existe")
        }
        print(entry.text)
    case "set":
        guard let type = DefaultsType(rawValue: try args.at(4, "el tipo")) else {
            throw SimctlError("Tipos: " + DefaultsType.allCases.map(\.rawValue).joined(separator: ", "))
        }
        try await Simctl.setDefault(udid, domain, key: args.at(3, "la clave"), type: type, text: args.at(5, "el valor"))
    case "delete": try await Simctl.deleteDefault(udid, domain, key: args.at(3, "la clave"))
    default: throw SimctlError("Usa list, get, set o delete")
    }
}

func touch(_ command: String, _ args: Arguments, _ device: Device) async throws {
    guard let input = await TouchInput(device.udid) else {
        throw SimctlError("Este Xcode no permite tocar el simulador desde CuySim")
    }
    func size() async throws -> ScreenSize { try await Simctl.screenSize(device) }
    func point(_ index: Int, _ size: ScreenSize) throws -> CGPoint {
        guard let unit = ScreenSize.Unit(rawValue: args.options["unit"] ?? "points") else {
            throw SimctlError("--unit admite: " + ScreenSize.Unit.allCases.map(\.rawValue).joined(separator: ", "))
        }
        guard let x = Double(try args.at(index, "x")), let y = Double(try args.at(index + 1, "y")) else {
            throw SimctlError("Las coordenadas deben ser números")
        }
        return try size.normalized(CGPoint(x: x, y: y), unit)
    }
    switch command {
    case "tap": try await input.tap(point(1, size()), hold: args.number("hold", default: 0))
    case "swipe":
        let seconds = try args.number("seconds", default: 0.3)
        if let direction = TouchInput.Direction(rawValue: try args.at(1, "up, down, left, right o las coordenadas")) {
            try await input.swipe(from: direction.start, to: direction.end, seconds: seconds)
        } else {
            let size = try await size()
            try await input.swipe(from: point(1, size), to: point(3, size), seconds: seconds)
        }
    case "pinch":
        guard let scale = Double(try args.at(1, "la escala")) else { throw SimctlError("La escala debe ser un número, como 2 o 0.5") }
        let center = try await args.positional.count > 2 ? point(2, size()) : CGPoint(x: 0.5, y: 0.5)
        try await input.pinch(scale, at: center)
    case "type": try await input.type(args.at(1, "el texto"), on: device.udid)
    default:
        guard let key = TouchInput.Key(rawValue: try args.at(1, "la tecla")) else {
            throw SimctlError("Teclas: " + TouchInput.Key.allCases.map(\.rawValue).joined(separator: ", "))
        }
        try await input.press(key)
    }
    // Los mensajes se envían aparte: sin esta pausa, el proceso podría acabar antes que ellos.
    try await Task.sleep(for: .milliseconds(150))
}

func video(_ args: Arguments) async throws {
    let action = try args.at(1, "trim o gif"), source = file(try args.at(2, "el video"))
    guard let output = args.options["output"].map(file) else { throw SimctlError("Falta --output") }
    let start = try args.number("start", default: 0)
    let end = try args.options["end"] == nil ? nil : args.number("end", default: 0)
    switch action {
    case "trim": try await VideoEdit.trim(source, from: start, to: end, output: output)
    case "gif":
        // El máximo evita que un número enorme no quepa en un entero.
        try await VideoEdit.gif(source, from: start, to: end, fps: args.number("fps", default: 15),
                                width: Int(min(args.number("width", default: 480), 4096)), output: output)
    default: throw SimctlError("Usa trim o gif")
    }
    print(output.path)
}

do { exit(try await run()) } catch {
    FileHandle.standardError.write(Data("cuysim: \(error.localizedDescription)\n".utf8))
    exit(1)
}
