import CoreGraphics
import CoreImage

/// Cómo ve los colores una persona con daltonismo, en su forma completa.
public enum Vision: String, CaseIterable, Sendable {
    case normal, protanopia, deuteranopia, tritanopia, achromatopsia

    /// Rojo, verde y azul de salida, en luz lineal. Las tres primeras son de Machado, Oliveira y Fernandes (2009),
    /// las mismas que usan los navegadores; la última es la luminancia.
    var matrix: [[CGFloat]]? {
        switch self {
        case .normal: nil
        case .protanopia: [[0.152286, 1.052583, -0.204868], [0.114503, 0.786281, 0.099216], [-0.003882, -0.048116, 1.051998]]
        case .deuteranopia: [[0.367322, 0.860646, -0.227968], [0.280085, 0.672501, 0.047413], [-0.011820, 0.042940, 0.968881]]
        case .tritanopia: [[1.255528, -0.076749, -0.178779], [-0.078411, 0.930809, 0.147602], [0.004733, 0.691367, 0.303900]]
        case .achromatopsia: Array(repeating: [0.2126, 0.7152, 0.0722], count: 3)
        }
    }
}

/// Lo que CuySim cambia de los colores al mostrar la pantalla. El simulador no cambia.
public struct Look: Equatable, Sendable {
    public var vision: Vision
    /// iOS avisa a las apps de que los colores están invertidos, pero de invertirlos se encarga la pantalla
    /// de un iPhone real, que el simulador no tiene.
    public var inverted: Bool

    public init(vision: Vision = .normal, inverted: Bool = false) {
        self.vision = vision
        self.inverted = inverted
    }

    public var isNormal: Bool { self == Look() }

    static let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    static let context = CIContext(options: [.workingColorSpace: linear, .cacheIntermediates: false])

    /// La imagen debe estar en luz lineal, como la da un `CIContext` normal.
    func apply(_ image: CIImage) -> CIImage {
        var image = image
        if inverted {
            // Se invierte el valor que se guarda, no la luz: así el gris medio se queda en gris medio.
            image = image.applyingFilter("CILinearToSRGBToneCurve")
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: -1, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: -1, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: -1, w: 0), "inputBiasVector": CIVector(x: 1, y: 1, z: 1, w: 0)])
                .applyingFilter("CISRGBToneCurveToLinear")
        }
        if let rows = vision.matrix {
            image = image.applyingFilter("CIColorMatrix", parameters: Dictionary(uniqueKeysWithValues: zip(
                ["inputRVector", "inputGVector", "inputBVector"], rows.map { CIVector(x: $0[0], y: $0[1], z: $0[2], w: 0) })))
                .applyingFilter("CIColorClamp")
        }
        return image
    }

    public func apply(_ image: CGImage) throws -> CGImage {
        guard !isNormal else { return image }
        let source = CIImage(cgImage: image)
        guard let result = Self.context.createCGImage(apply(source), from: source.extent, format: .RGBA8,
                                                      colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) else {
            throw SimctlError(L("No se pudieron cambiar los colores.", "The colors could not be changed."))
        }
        return result
    }
}
