import CoreGraphics
import Foundation
import IOSurface
import SimulatorScreen

/// Pantalla del simulador leída de memoria, sin lanzar procesos. Ver SimulatorScreen.h.
public struct DirectScreen: @unchecked Sendable {
    let surface: IOSurfaceRef
    public let orientation: ScreenOrientation

    struct Version: Equatable { let surface: IOSurfaceID, seed: UInt32, orientation: ScreenOrientation }
    /// Cambia cada vez que el simulador dibuja algo o gira.
    var version: Version { Version(surface: IOSurfaceGetID(surface), seed: IOSurfaceGetSeed(surface), orientation: orientation) }

    public static func find(_ udid: String) async -> DirectScreen? {
        var orientation: UInt = 0
        guard let folder = Simctl.developerDir,
              let surface = CuyCopySimulatorSurface(udid, folder, Simctl.deviceSet.last, &orientation),
              IOSurfaceGetPixelFormat(surface) == 0x4247_5241 /* BGRA */ else { return nil }
        return DirectScreen(surface: surface, orientation: ScreenOrientation(screen: orientation))
    }

    /// Copia lo que se ve ahora mismo, ya derecho.
    func image() async -> CGImage? {
        IOSurfaceLock(surface, .readOnly, nil)
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }
        let context = CGContext(
            data: IOSurfaceGetBaseAddress(surface), width: IOSurfaceGetWidth(surface), height: IOSurfaceGetHeight(surface),
            bitsPerComponent: 8, bytesPerRow: IOSurfaceGetBytesPerRow(surface),
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        return context?.makeImage().flatMap { try? orientation.upright($0) }
    }
}
