import CoreGraphics
import Foundation
import IOSurface
import SimulatorScreen

/// Pantalla del simulador leída de memoria, sin lanzar procesos. Ver SimulatorScreen.h.
public struct DirectScreen: @unchecked Sendable {
    let surface: IOSurfaceRef

    /// Cambia cada vez que el simulador dibuja algo.
    var version: UInt64 { UInt64(IOSurfaceGetID(surface)) << 32 | UInt64(IOSurfaceGetSeed(surface)) }

    public static func find(_ udid: String) async -> DirectScreen? {
        guard let folder = Simctl.developerDir,
              let surface = CuyCopySimulatorSurface(udid, folder, Simctl.deviceSet.last),
              IOSurfaceGetPixelFormat(surface) == 0x4247_5241 /* BGRA */ else { return nil }
        return DirectScreen(surface: surface)
    }

    /// Copia lo que se ve ahora mismo.
    func image() async -> CGImage? {
        IOSurfaceLock(surface, .readOnly, nil)
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }
        let context = CGContext(
            data: IOSurfaceGetBaseAddress(surface), width: IOSurfaceGetWidth(surface), height: IOSurfaceGetHeight(surface),
            bitsPerComponent: 8, bytesPerRow: IOSurfaceGetBytesPerRow(surface),
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        return context?.makeImage()
    }
}
