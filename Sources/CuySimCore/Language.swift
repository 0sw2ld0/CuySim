import Foundation

/// Texto en el idioma del Mac: español o, para el resto, inglés.
public func L(_ es: String, _ en: String) -> String {
    Locale.preferredLanguages.first?.hasPrefix("es") == true ? es : en
}
