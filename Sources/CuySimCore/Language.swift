import Foundation

/// Texto en el idioma del Mac: español o, para el resto, inglés.
public func L(_ es: String, _ en: String) -> String {
    Locale.preferredLanguages.first?.hasPrefix("es") == true ? es : en
}

/// Un nombre entre las comillas de cada idioma.
public func quoted(_ name: String) -> String { L("«\(name)»", "“\(name)”") }
