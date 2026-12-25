import CoreGraphics
import Foundation
import SimulatorScreen

/// Cómo está girado el teléfono. El simulador siempre entrega la pantalla en vertical, así que en
/// horizontal hay que girar la imagen, y deshacer ese giro al tocar.
public enum ScreenOrientation: String, CaseIterable, Sendable {
    /// `left` es acostado hacia la izquierda, con la parte de arriba del teléfono a la izquierda.
    case portrait, left, right, upsideDown = "upside-down"

    /// - screen: lo que dice la pantalla del simulador, de 1 a 4.
    init(screen: UInt) {
        self = [2: .upsideDown, 3: .right, 4: .left][screen] ?? .portrait
    }

    /// Número de UIDeviceOrientation.
    var device: UInt32 {
        switch self {
        case .portrait: 1
        case .upsideDown: 2
        case .left: 3
        case .right: 4
        }
    }

    public var isLandscape: Bool { self == .left || self == .right }

    /// Un iPhone no se pone cabeza abajo: ese paso se salta para que cada giro se note.
    public func turned(left: Bool, isPad: Bool) -> ScreenOrientation {
        let ring: [ScreenOrientation] = isPad ? [.portrait, .left, .upsideDown, .right] : [.portrait, .left, .right]
        let index = ring.firstIndex(of: self) ?? 0
        return ring[(index + (left ? 1 : ring.count - 1)) % ring.count]
    }

    /// De la pantalla derecha a la vertical del simulador, de 0 a 1 y desde arriba a la izquierda.
    public func native(_ point: CGPoint) -> CGPoint {
        switch self {
        case .portrait: point
        case .left: CGPoint(x: 1 - point.y, y: point.x)
        case .right: CGPoint(x: point.y, y: 1 - point.x)
        case .upsideDown: CGPoint(x: 1 - point.x, y: 1 - point.y)
        }
    }

    /// El borde físico que corresponde a uno de la pantalla derecha.
    func native(_ edge: CuyScreenEdge) -> CuyScreenEdge {
        // En el sentido de las agujas del reloj.
        let ring: [CuyScreenEdge] = [.top, .right, .bottom, .left]
        guard let index = ring.firstIndex(of: edge) else { return edge }
        let steps = switch self {
        case .portrait: 0
        case .left: 1
        case .upsideDown: 2
        case .right: 3
        }
        return ring[(index + steps) % 4]
    }

    /// Lo que mide la pantalla una vez derecha.
    public func size(_ native: CGSize) -> CGSize { isLandscape ? CGSize(width: native.height, height: native.width) : native }

    /// Endereza una imagen vertical del simulador, con el origen abajo a la izquierda como en Core Graphics.
    func transform(_ native: CGSize) -> CGAffineTransform {
        switch self {
        case .portrait: .identity
        case .left: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: native.height, ty: 0)
        case .right: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: native.width)
        case .upsideDown: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: native.width, ty: native.height)
        }
    }

    public func upright(_ image: CGImage) throws -> CGImage {
        guard self != .portrait else { return image }
        let native = CGSize(width: image.width, height: image.height), size = size(native)
        let opaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        guard let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue
                | (opaque ? CGImageAlphaInfo.noneSkipFirst : .premultipliedFirst).rawValue) else {
            throw SimctlError(L("No se pudo girar la imagen.", "The image could not be rotated."))
        }
        context.interpolationQuality = .none
        context.concatenate(transform(native))
        context.draw(image, in: CGRect(origin: .zero, size: native))
        guard let turned = context.makeImage() else { throw SimctlError(L("No se pudo girar la imagen.", "The image could not be rotated.")) }
        return turned
    }
}

extension ScreenSize {
    /// Las mismas medidas con el teléfono girado.
    public func turned(_ orientation: ScreenOrientation) -> ScreenSize {
        ScreenSize(pixels: orientation.size(pixels), scale: scale)
    }
}

extension Simctl {
    /// Vertical si no se puede saber.
    public static func orientation(_ udid: String) async -> ScreenOrientation {
        await coreSimulator { folder, set in
            var value: UInt = 0
            _ = CuyCopySimulatorSurface(udid, folder, set, &value)
            return ScreenOrientation(screen: value)
        } ?? .portrait
    }

    /// La app decide si gira con el teléfono.
    public static func rotate(_ udid: String, to orientation: ScreenOrientation) async throws {
        guard await coreSimulator({ CuyRotateSimulator(udid, $0, $1, orientation.device) }) == true else {
            throw SimctlError(L("Este Xcode no permite girar el simulador desde CuySim.", "This Xcode can’t rotate the simulator from CuySim."))
        }
    }

    public static func simulateMemoryWarning(_ udid: String) async throws {
        guard await coreSimulator({ CuySimulateMemoryWarning(udid, $0, $1) }) == true else {
            throw SimctlError(L("Este Xcode no permite avisar de poca memoria.", "This Xcode can’t send a memory warning."))
        }
    }

    /// El mismo gesto que Device ▸ Shake en el Simulador.
    public static func shake(_ udid: String) async throws {
        try await run(["spawn", udid, "notifyutil", "-p", "com.apple.UIKit.SimulatorShake"])
    }

    public static func shutdown(_ udid: String) async throws { try await run(["shutdown", udid]) }

    /// Llama a CoreSimulator fuera del hilo principal. `nil` si no se encuentra Xcode.
    static func coreSimulator<T: Sendable>(_ call: @escaping @Sendable (_ folder: String, _ set: String?) -> T) async -> T? {
        guard let developerDir else { return nil }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: call(developerDir, deviceSet.last)) }
        }
    }
}
