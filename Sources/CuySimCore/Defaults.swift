import Foundation

/// Tipos que admite UserDefaults.
public enum DefaultsType: String, CaseIterable, Sendable {
    case string, integer, real, boolean, date, data, array, dictionary
}

/// Un valor guardado. `text` es su forma editable: según el tipo, el texto tal cual, un número,
/// true o false, una fecha ISO 8601, bytes en hexadecimal o, en listas y diccionarios, XML de plist.
public struct DefaultsEntry: Identifiable, Hashable, Sendable {
    public let key: String
    public let type: DefaultsType
    public let text: String
    /// Una línea para mostrar en la lista.
    public let summary: String
    public var id: String { key }

    init?(key: String, object: Any) {
        guard let (type, text) = DefaultsValue.describe(object) else { return nil }
        self.key = key
        self.type = type
        self.text = text
        summary = switch object {
        case let data as Data: DefaultsValue.summary(of: data)
        case let list as [Any]: list.count == 1 ? L("1 elemento", "1 item") : L("\(list.count) elementos", "\(list.count) items")
        case let map as [String: Any]: map.count == 1 ? L("1 clave", "1 key") : L("\(map.count) claves", "\(map.count) keys")
        default: String(text.prefix(300)).replacingOccurrences(of: "\n", with: " ")
        }
    }
}

public enum DefaultsValue {
    static func describe(_ object: Any) -> (DefaultsType, String)? {
        switch object {
        case let string as String: return (.string, string)
        case let date as Date: return (.date, date.ISO8601Format())
        case let data as Data: return (.data, data.map { String(format: "%02x", $0) }.joined())
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return (.boolean, number.boolValue ? "true" : "false") }
            if CFNumberIsFloatType(number) { return (.real, "\(number.doubleValue)") }
            return (.integer, number.stringValue)
        case is [Any]: return (try? xml(object)).map { (.array, $0) }
        case is [String: Any]: return (try? xml(object)).map { (.dictionary, $0) }
        default: return nil
        }
    }

    /// Los datos suelen ser JSON: si se pueden leer, se leen.
    static func summary(of data: Data) -> String {
        let size = data.count == 1 ? "1 byte" : "\(data.count) bytes"
        guard !data.isEmpty, let text = String(data: data.prefix(300), encoding: .utf8),
              !text.unicodeScalars.contains(where: { $0.value < 32 && $0 != "\n" && $0 != "\t" && $0 != "\r" }) else { return size }
        return "\(size) · \(text.replacingOccurrences(of: "\n", with: " "))"
    }

    /// Lo que se escribe al crear una clave de cada tipo.
    public static func initialText(_ type: DefaultsType) -> String {
        switch type {
        case .string, .data: ""
        case .integer, .real: "0"
        case .boolean: "false"
        case .date: Date().ISO8601Format()
        case .array: "<array>\n\t<string></string>\n</array>"
        case .dictionary: "<dict>\n\t<key></key>\n\t<string></string>\n</dict>"
        }
    }

    public static func isValid(_ type: DefaultsType, _ text: String) -> Bool { (try? fragment(type, text)) != nil }

    /// Convierte el texto editado en un valor del tipo indicado, o explica qué falla.
    static func object(_ type: DefaultsType, _ text: String) throws -> Any {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch type {
        case .string: return text
        case .integer:
            if let value = Int64(trimmed) { return NSNumber(value: value) }
            if let value = UInt64(trimmed) { return NSNumber(value: value) }
            throw SimctlError(L("«\(trimmed)» no es un número entero.", "“\(trimmed)” isn’t a whole number."))
        case .real:
            guard let value = Double(trimmed) else {
                throw SimctlError(L("«\(trimmed)» no es un número. Usa punto para los decimales.",
                                    "“\(trimmed)” isn’t a number. Use a point for decimals."))
            }
            return NSNumber(value: value)
        case .boolean:
            switch trimmed.lowercased() {
            case "true", "yes", "1": return true
            case "false", "no", "0": return false
            default: throw SimctlError(L("Usa true o false.", "Use true or false."))
            }
        case .date:
            guard let date = try? Date(trimmed, strategy: .iso8601) else {
                throw SimctlError(L("Escribe la fecha así: 2026-12-31T23:59:00Z", "Write the date like this: 2026-12-31T23:59:00Z"))
            }
            return date
        case .data:
            let digits = Array(text.filter { !$0.isWhitespace })
            let bytes = stride(from: 0, to: digits.count - 1, by: 2).compactMap { index -> UInt8? in
                guard digits[index].isHexDigit, digits[index + 1].isHexDigit else { return nil }
                return UInt8(String(digits[index...index + 1]), radix: 16)
            }
            guard digits.count.isMultiple(of: 2), bytes.count * 2 == digits.count else {
                throw SimctlError(L("Los datos van en hexadecimal: dos cifras por byte, como 0a ff.",
                                    "Data is written in hexadecimal: two digits per byte, like 0a ff."))
            }
            return Data(bytes)
        case .array, .dictionary:
            let object: Any
            do {
                object = try PropertyListSerialization.propertyList(
                    from: Data("\(opening)\(trimmed)\(closing)".utf8), format: nil)
            } catch { throw SimctlError(L("El XML no es válido.", "The XML isn’t valid.")) }
            if type == .array, object is [Any] { return object }
            if type == .dictionary, object is [String: Any] { return object }
            throw SimctlError(type == .array ? L("Debe empezar por <array>.", "It must start with <array>.")
                                             : L("Debe empezar por <dict>.", "It must start with <dict>."))
        }
    }

    /// El valor como fragmento de plist. `defaults` lo entiende con su tipo exacto; con texto
    /// normal tendría que adivinarlo.
    static func fragment(_ type: DefaultsType, _ text: String) throws -> String {
        let object = try object(type, text)
        let fragment = try xml(object)
        // Un carácter nulo cortaría la orden a la mitad: mejor avisar que guardar otra cosa.
        guard !fragment.contains("\0"), let copy = try? PropertyListSerialization.propertyList(
            from: Data("\(opening)\(fragment)\(closing)".utf8), format: nil),
              (copy as AnyObject).isEqual(object) || type == .date || "\(object)" == "nan" else {
            throw SimctlError(L("El valor tiene caracteres que no se pueden guardar.", "The value has characters that can’t be saved."))
        }
        return fragment
    }

    private static let opening = "<plist version=\"1.0\">", closing = "</plist>"

    private static func xml(_ object: Any) throws -> String {
        let document = String(decoding: try PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0),
                              as: UTF8.self)
        guard let start = document.range(of: opening), let end = document.range(of: closing, options: .backwards) else {
            throw SimctlError(L("El valor no se puede leer.", "The value can’t be read."))
        }
        // Solo los saltos que añade el documento: los de un texto forman parte de él.
        return String(document[start.upperBound..<end.lowerBound]).trimmingCharacters(in: .newlines)
    }
}

/// Un archivo de preferencias: el de la app o el de un grupo que comparte con sus extensiones.
public struct DefaultsDomain: Identifiable, Hashable, Sendable {
    public let name: String
    public let isGroup: Bool
    let path: String
    public var id: String { name }

    init(name: String, container: String, isGroup: Bool) {
        self.name = name
        self.isGroup = isGroup
        path = "\(container)/Library/Preferences/\(name).plist"
    }
}

/// Los cambios pasan por `defaults` dentro del simulador, que avisa a cfprefsd. Si se editara el
/// archivo a mano, cfprefsd lo pisaría con su copia. La ruta completa, con «.plist», es
/// imprescindible: con solo el nombre, `defaults` escribe en un archivo que la app no lee.
extension Simctl {
    public static func defaultsDomains(_ udid: String, _ bundleID: String) async throws -> [DefaultsDomain] {
        let container: String
        do { container = line(try await run(["get_app_container", udid, bundleID, "data"])) } catch {
            throw SimctlError(L("No se encuentran los datos de \(bundleID). Comprueba que está instalada en este simulador.",
                                "The data of \(bundleID) can’t be found. Check that it’s installed on this simulator."))
        }
        guard container.hasPrefix("/") else { throw SimctlError(L("La app no tiene datos.", "The app has no data.")) }
        let groups = (try? await run(["get_app_container", udid, bundleID, "groups"])) ?? Data()
        return [DefaultsDomain(name: bundleID, container: container, isGroup: false)] + parseGroups(groups)
    }

    /// Cada línea es «identificador<tabulador>ruta».
    static func parseGroups(_ data: Data) -> [DefaultsDomain] {
        String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { row in
            let parts = row.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2, parts[1].hasPrefix("/") else { return nil }
            return DefaultsDomain(name: String(parts[0]), container: String(parts[1]), isGroup: true)
        }
        .sorted { $0.name < $1.name }
    }

    public static func defaults(_ udid: String, _ domain: DefaultsDomain) async throws -> [DefaultsEntry] {
        // A un archivo y no a la salida estándar: así llega en binario, que admite cualquier texto.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("cuysim-\(UUID().uuidString).plist")
        defer { try? FileManager.default.removeItem(at: file) }
        try await run(["spawn", udid, "defaults", "export", domain.path, file.path])
        return try parseDefaults(Data(contentsOf: file))
    }

    static func parseDefaults(_ data: Data) throws -> [DefaultsEntry] {
        guard let values = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw SimctlError(L("No se pudieron leer los datos guardados.", "The saved data could not be read."))
        }
        return values.compactMap { DefaultsEntry(key: $0.key, object: $0.value) }
            .sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
    }

    /// Escribe una sola clave: las que la app cambie mientras tanto no se tocan.
    public static func setDefault(_ udid: String, _ domain: DefaultsDomain, key: String, type: DefaultsType,
                                  text: String) async throws {
        guard !key.isEmpty else { throw SimctlError(L("Escribe el nombre de la clave.", "Enter the key name.")) }
        let fragment = try DefaultsValue.fragment(type, text)
        try await run(["spawn", udid, "defaults", "write", domain.path, key, fragment])
        guard try await defaults(udid, domain).first(where: { $0.key == key })?.type == type else {
            throw SimctlError(L("El simulador no guardó «\(key)».", "The simulator didn’t save “\(key)”."))
        }
    }

    public static func deleteDefault(_ udid: String, _ domain: DefaultsDomain, key: String) async throws {
        guard try await defaults(udid, domain).contains(where: { $0.key == key }) else {
            throw SimctlError(L("La clave «\(key)» no existe.", "The key “\(key)” doesn’t exist."))
        }
        try await run(["spawn", udid, "defaults", "delete", domain.path, key])
    }

    private static func line(_ data: Data) -> String {
        String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
