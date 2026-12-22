import CoreGraphics
import Foundation

/// Dónde está la pantalla del dispositivo dentro de una ventana del Simulador.
///
/// macOS dice el tamaño de la ventana sin pedir permisos, pero no lo que hay dentro. El resto sale
/// de las medidas del marco que Xcode instala: la ventana es tan ancha como el marco, y el marco
/// queda pegado abajo, con la barra de título encima.
public struct SimulatorWindow: Sendable, Equatable {
    /// Pantalla en puntos.
    let screen: CGSize
    /// Lo que ocupa el marco a cada lado, en los mismos puntos. Cero si se ocultan los marcos.
    let left, right, top, bottom: CGFloat

    /// Rectángulo de la pantalla, con el origen arriba a la izquierda; nil si la ventana no
    /// corresponde a este dispositivo en vertical.
    public func screenRect(in window: CGRect) -> CGRect? {
        let scale = window.width / (screen.width + left + right)
        let height = (screen.height + top + bottom) * scale
        // Lo que sobra arriba es la barra de título, con o sin botones.
        guard (20...130).contains(window.height - height) else { return nil }
        return CGRect(x: window.minX + left * scale, y: window.maxY - (bottom + screen.height) * scale,
                      width: screen.width * scale, height: screen.height * scale)
    }
}

extension Simctl {
    public static func window(_ device: Device, showsBezels: Bool) async throws -> SimulatorWindow? {
        guard let profile = try await profile(device),
              let width = profile["mainScreenWidth"] as? NSNumber, let height = profile["mainScreenHeight"] as? NSNumber,
              let scale = profile["mainScreenScale"] as? NSNumber, scale.doubleValue > 0 else { return nil }
        let screen = CGSize(width: width.doubleValue / scale.doubleValue, height: height.doubleValue / scale.doubleValue)
        guard showsBezels else { return SimulatorWindow(screen: screen, left: 0, right: 0, top: 0, bottom: 0) }

        struct Chrome: Decodable {
            struct Images: Decodable {
                struct Sizing: Decodable { let leftWidth, rightWidth, topHeight, bottomHeight: CGFloat }
                struct Padding: Decodable { let top, left, bottom, right: CGFloat }
                let sizing: Sizing
                let devicePadding: Padding?
            }
            let images: Images
        }
        guard let name = (profile["chromeIdentifier"] as? String)?.split(separator: ".").last,
              let data = FileManager.default.contents(
                atPath: "/Library/Developer/DeviceKit/Chrome/\(name).devicechrome/Contents/Resources/chrome.json") else { return nil }
        let images = try JSONDecoder().decode(Chrome.self, from: data).images
        let padding = images.devicePadding
        return SimulatorWindow(screen: screen,
                               left: images.sizing.leftWidth + (padding?.left ?? 0),
                               right: images.sizing.rightWidth + (padding?.right ?? 0),
                               top: images.sizing.topHeight + (padding?.top ?? 0),
                               bottom: images.sizing.bottomHeight + (padding?.bottom ?? 0))
    }
}
