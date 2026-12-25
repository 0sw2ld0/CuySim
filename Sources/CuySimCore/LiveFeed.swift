import CoreGraphics
import Foundation

/// Imágenes seguidas de la pantalla.
///
/// Lo normal es leerla de memoria (`DirectScreen`). Si no se puede, se recurre a simctl. Cada captura de simctl tarda unos 100 ms, casi todos en
/// arrancar el proceso: para ir fluido se solapan varias, pero solo mientras algo se mueve.
/// Con la pantalla quieta basta una captura de vez en cuando, y así no se gasta CPU.
@MainActor
public final class LiveFeed {
    public enum Pace: Sendable { case visible, hidden }

    private let capture: @Sendable (String) async throws -> Data
    private let findScreen: @Sendable (String) async -> DirectScreen?
    private var screen: DirectScreen?
    private var version: DirectScreen.Version?
    private var nextSearch: ContinuousClock.Instant
    private var searching = false
    /// Si la imagen llega de memoria y no de simctl.
    public var isDirect: Bool { screen != nil }
    private let workers: Int
    private let stagger: Duration = .milliseconds(40)
    private let clock = ContinuousClock()

    private var lastData: Data?
    private var lastDevice: String?
    private var lastChange: ContinuousClock.Instant
    private var nextStart: ContinuousClock.Instant
    private var issued = 0
    private var newest = 0      // última captura recibida
    private var displayed = 0   // última captura mostrada
    /// Capturas pedidas desde el principio; sirve para medir el gasto.
    public private(set) var captures = 0

    public init(workers: Int? = nil,
                screen: @escaping @Sendable (String) async -> DirectScreen? = { await DirectScreen.find($0) },
                capture: @escaping @Sendable (String) async throws -> Data = { try await Simctl.liveFrame($0) }) {
        let info = ProcessInfo.processInfo
        self.workers = workers ?? (info.isLowPowerModeEnabled || info.activeProcessorCount < 8 ? 2 : 3)
        self.capture = capture
        findScreen = screen
        nextSearch = clock.now
        lastChange = clock.now
        nextStart = clock.now
    }

    /// Funciona hasta que se cancela la tarea que lo llama.
    /// - device: simulador que se muestra, o nil si no hay ninguno encendido.
    public func run(device: @escaping @MainActor () -> String?, pace: @escaping @MainActor () -> Pace,
                    onFrame: @escaping @MainActor (String, CGImage, ScreenOrientation) -> Void,
                    onError: @escaping @MainActor (String, Error) -> Void) async {
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<workers {
                group.addTask { await self.work(index, device, pace, onFrame, onError) }
            }
        }
    }

    private func work(_ index: Int, _ device: @MainActor () -> String?, _ pace: @MainActor () -> Pace,
                      _ onFrame: @MainActor (String, CGImage, ScreenOrientation) -> Void,
                      _ onError: @MainActor (String, Error) -> Void) async {
        while !Task.isCancelled {
            guard let id = device() else {
                try? await Task.sleep(for: .milliseconds(200))
                continue
            }
            if id != lastDevice {
                lastDevice = id
                lastData = nil
                lastChange = clock.now
                self.screen = nil
                version = nil
                nextSearch = clock.now
            }
            // Se busca de nuevo a menudo: al girar cambia la orientación, y al reiniciar la memoria es otra.
            if index == 0, clock.now >= nextSearch {
                nextSearch = clock.now + (pace() == .visible ? .milliseconds(250) : .seconds(1))
                if screen == nil {
                    let found = await findScreen(id)
                    guard device() == id else { continue }
                    screen = found
                } else if !searching {
                    // Buscar tarda más que una imagen: se sigue enseñando la que ya se conoce.
                    searching = true
                    Task {
                        let found = await findScreen(id)
                        searching = false
                        if lastDevice == id { screen = found }
                    }
                }
            }
            if let screen {
                guard index == 0 else {
                    try? await Task.sleep(for: .milliseconds(200))
                    continue
                }
                let current = screen.version
                if current != version, let image = await screen.image(), device() == id {
                    version = current
                    onFrame(id, image, screen.orientation)
                }
                try? await Task.sleep(for: .milliseconds(pace() == .visible ? 16 : 500))
                continue
            }
            let moving = pace() == .visible && clock.now - lastChange < .seconds(1.5)
            // Los refuerzos descansan mientras la pantalla está quieta.
            guard index == 0 || moving else {
                try? await Task.sleep(for: .milliseconds(60))
                continue
            }
            // Repartir los comienzos para que las imágenes lleguen a ritmo parejo.
            let start = max(clock.now, nextStart)
            nextStart = start + stagger
            if start > clock.now { try? await Task.sleep(until: start, clock: clock) }

            issued += 1
            captures += 1
            let ticket = issued
            do {
                let data = try await capture(id)
                // Llegó tarde: ya se mostró una más nueva, o se cambió de simulador.
                guard ticket > newest, device() == id, !Task.isCancelled else { continue }
                newest = ticket
                if data != lastData {
                    lastData = data
                    lastChange = clock.now
                    let image = try await Self.decode(data)
                    if ticket > displayed, device() == id {
                        displayed = ticket
                        // Por esta vía no se sabe si está girado.
                        onFrame(id, image, .portrait)
                    }
                }
            } catch {
                if device() == id, !Task.isCancelled { onError(id, error) }
                lastData = nil
                try? await Task.sleep(for: .seconds(1))
            }
            if index == 0, !(pace() == .visible && clock.now - lastChange < .seconds(1.5)) {
                try? await Task.sleep(for: .milliseconds(pace() == .visible ? 120 : 1500))
            }
        }
    }

    /// Descomprime fuera del hilo principal, para no frenar la interfaz.
    private nonisolated static func decode(_ data: Data) async throws -> CGImage {
        try ImageFile.decode(data, immediately: true)
    }
}
