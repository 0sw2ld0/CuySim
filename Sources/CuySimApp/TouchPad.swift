import AppKit
import Carbon
import CuySimCore
import SwiftUI

/// Capa sobre la pantalla en vivo que convierte el ratón y el teclado en toques y teclas del simulador.
struct TouchPad: NSViewRepresentable {
    let input: TouchInput
    /// Avisa de cada toque, para dibujarlos en el video.
    let onTouch: (TouchInput.Phase, CGPoint, TimeInterval) -> Void
    let onPaste: (String) -> Void
    let needsKeyboardMatch: () -> Bool
    let matchKeyboard: (_ then: @escaping @MainActor () async -> Void) -> Void

    func makeNSView(context: Context) -> PadView { PadView() }

    func updateNSView(_ view: PadView, context: Context) {
        if view.input !== input { view.release() }
        view.input = input
        view.onTouch = onTouch
        view.onPaste = onPaste
        view.needsKeyboardMatch = needsKeyboardMatch
        view.matchKeyboard = matchKeyboard
    }

    static func dismantleNSView(_ view: PadView, coordinator: ()) { view.release() }

    final class PadView: NSView {
        var input: TouchInput?
        var onTouch: ((TouchInput.Phase, CGPoint, TimeInterval) -> Void)?
        var onPaste: ((String) -> Void)?
        var needsKeyboardMatch: () -> Bool = { false }
        var matchKeyboard: (_ then: @escaping @MainActor () async -> Void) -> Void = { _ in }
        /// Dónde está apoyado el dedo.
        private var finger: CGPoint?
        /// Hacia dónde va. SimulatorKit descarta los movimientos con menos de 16 ms entre sí, así que
        /// se envían a ritmo fijo y no según llegan.
        private var goal: CGPoint?
        private var smooth = false
        /// Los dos dedos de un pellizco: dónde están y hacia dónde van.
        private var pinch: (CGPoint, CGPoint)?
        private var pinchGoal: (CGPoint, CGPoint)?
        private var center = CGPoint.zero
        private var spread: CGFloat = 0
        /// Muestran dónde están los dos dedos.
        private let dots = [Dot(), Dot()]
        private var flagsMonitor: Any?
        private var pace: Timer?
        private var scrollEnd: DispatchWorkItem?
        private var keys: [UInt16: NSEvent] = [:]
        private var modifiers: Set<UInt32> = []
        /// Teclas que esperan a que el iPhone cambie de idioma. `nil` si no hay que esperar.
        private var waiting: [NSEvent]?
        /// Te fuiste a otro control durante la espera: ya no llegará el aviso de tecla soltada.
        private var leftWhileWaiting = false

        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }
        /// El primer clic ya toca, aunque vengas de otra app.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var focusRingType: NSFocusRingType { get { .none } set {} }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

        // MARK: Ayuda para pellizcar

        /// Con ⌥ sobre la pantalla se ven los dos dedos antes de pulsar, como en el Simulador.
        private func hover(_ event: NSEvent) {
            guard pinch == nil else { return }
            let place = convert(window?.mouseLocationOutsideOfEventStream ?? event.locationInWindow, from: nil)
            let visible = event.modifierFlags.contains(.option) && finger == nil && bounds.contains(place)
            showDots(visible ? opposite(CGPoint(x: place.x / max(bounds.width, 1), y: place.y / max(bounds.height, 1))) : nil)
        }

        private func showDots(_ fingers: (CGPoint, CGPoint)?) {
            guard let fingers else { return dots.forEach { $0.isHidden = true } }
            // Unos 44 puntos de iPhone: lo que ocupa un dedo.
            let size = bounds.width * 0.11
            for (dot, point) in zip(dots, [fingers.0, fingers.1]) {
                if dot.superview == nil { addSubview(dot) }
                dot.frame = CGRect(x: point.x * bounds.width - size / 2, y: point.y * bounds.height - size / 2, width: size, height: size)
                dot.isHidden = false
            }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }

        override func mouseEntered(with event: NSEvent) { hover(event) }
        override func mouseMoved(with event: NSEvent) { hover(event) }
        override func mouseExited(with event: NSEvent) { if pinch == nil { showDots(nil) } }
        /// Los círculos no reciben clics.
        override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

        /// Suelta todo: nada debe quedar pulsado en el simulador si esta vista deja de recibir eventos.
        func release(droppingKeys: Bool = true) {
            endScroll()
            if let finger { send(.up, finger) }
            endPinch()
            pace?.invalidate()
            pace = nil
            if waiting != nil {
                leftWhileWaiting = true
                // Lo que ya escribiste se envía entero; `sendWaiting` suelta las teclas al acabar.
                guard droppingKeys else { return }
                waiting = []
            }
            releaseKeys()
            match([])
        }

        private func releaseKeys() {
            for event in keys.values { input?.key(up(event)) }
            keys = [:]
        }

        private func send(_ phase: TouchInput.Phase, _ point: CGPoint) {
            finger = phase == .up ? nil : point
            if phase != .move {
                pace?.invalidate()
                pace = nil
                goal = finger
            }
            input?.touch(phase, at: point)
            onTouch?(phase, TouchInput.clamped(point), ProcessInfo.processInfo.systemUptime)
        }

        private func go(to point: CGPoint, smooth: Bool) {
            goal = point
            self.smooth = smooth
            startPace()
        }

        private func startPace() {
            guard pace == nil else { return }
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.step() }
            }
            pace = timer
            // El modo habitual se detiene mientras se arrastra el ratón.
            RunLoop.main.add(timer, forMode: .common)
        }

        private func step() {
            if let from = pinch, let to = pinchGoal, from != to {
                pinch = to
                showDots(to)
                input?.pinch(.move, to.0, to.1)
                return
            }
            guard let finger, let goal, finger != goal else {
                pace?.invalidate()
                pace = nil
                return
            }
            let rest = CGSize(width: goal.x - finger.x, height: goal.y - finger.y)
            let near = !smooth || hypot(rest.width, rest.height) < 0.004
            send(.move, near ? goal : CGPoint(x: finger.x + rest.width * 0.35, y: finger.y + rest.height * 0.35))
        }

        private func point(_ event: NSEvent) -> CGPoint {
            let place = convert(event.locationInWindow, from: nil)
            return CGPoint(x: place.x / max(bounds.width, 1), y: place.y / max(bounds.height, 1))
        }

        // MARK: Ratón

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            endScroll()
            let place = point(event)
            if event.modifierFlags.contains(.option) { startPinch(opposite(place)) } else { send(.down, place) }
        }
        override func mouseDragged(with event: NSEvent) {
            if pinch != nil { return movePinch(opposite(point(event))) }
            if finger != nil { go(to: point(event), smooth: false) }
        }
        override func mouseUp(with event: NSEvent) {
            endPinch()
            if finger != nil { send(.up, point(event)) }
            hover(event)
        }

        // MARK: Pellizcar

        /// Con ⌥, el segundo dedo está al otro lado del centro, como en el Simulador.
        private func opposite(_ point: CGPoint) -> (CGPoint, CGPoint) { (point, CGPoint(x: 1 - point.x, y: 1 - point.y)) }

        override func magnify(with event: NSEvent) {
            if event.phase.contains(.began) {
                endScroll()
                // Para acercar se empieza con los dedos juntos, y para alejar, separados.
                center = point(event)
                spread = event.magnification < 0 ? 0.7 : 0.15
                startPinch(TouchInput.pair(around: center, spread: spread))
            }
            guard pinch != nil else { return }
            spread *= 1 + event.magnification
            movePinch(TouchInput.pair(around: center, spread: spread))
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) { endPinch() }
        }

        private func startPinch(_ fingers: (CGPoint, CGPoint)) {
            if let finger { send(.up, finger) }
            endPinch()
            pinch = fingers
            pinchGoal = fingers
            showDots(fingers)
            input?.pinch(.down, fingers.0, fingers.1)
        }

        private func movePinch(_ fingers: (CGPoint, CGPoint)) {
            pinchGoal = fingers
            startPace()
        }

        private func endPinch() {
            guard let last = pinchGoal else { return }
            pinch = nil
            pinchGoal = nil
            showDots(nil)
            input?.pinch(.up, last.0, last.1)
        }

        // MARK: Desplazarse

        /// Desplazarse es arrastrar un dedo. iOS añade la inercia, así que la del trackpad se ignora.
        override func scrollWheel(with event: NSEvent) {
            guard pinch == nil, event.momentumPhase.isEmpty, NSEvent.pressedMouseButtons == 0 else { return }
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) { return endScroll() }
            let step: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
            let move = CGSize(width: event.scrollingDeltaX * step / max(bounds.width, 1),
                              height: event.scrollingDeltaY * step / max(bounds.height, 1))
            guard move != .zero else { return }
            var from = goal ?? Self.inside(point(event))
            // Al llegar al borde, el dedo se levanta y vuelve a empezar donde está el ratón.
            if finger != nil, Self.inside(from) != from {
                send(.up, from)
                from = Self.inside(point(event))
            }
            if finger == nil { send(.down, from) }
            // La rueda da saltos grandes; repartidos se ven como un dedo.
            go(to: CGPoint(x: from.x + move.width, y: from.y + move.height), smooth: !event.hasPreciseScrollingDeltas)
            scrollEnd?.cancel()
            let end = DispatchWorkItem { [weak self] in self?.endScroll() }
            scrollEnd = end
            // Una rueda normal no avisa cuando termina; un trackpad sí, y esto es solo por si acaso.
            DispatchQueue.main.asyncAfter(deadline: .now() + (event.phase.isEmpty ? 0.3 : 1), execute: end)
        }

        private func endScroll() {
            guard scrollEnd != nil else { return }
            scrollEnd?.cancel()
            scrollEnd = nil
            if let goal, finger != nil { send(.up, goal) }
        }

        /// Lejos de los bordes, para que desplazarse no abra gestos del sistema.
        private static func inside(_ point: CGPoint) -> CGPoint {
            CGPoint(x: min(max(point.x, 0.05), 0.95), y: min(max(point.y, 0.08), 0.92))
        }

        // MARK: Teclado

        override func keyDown(with event: NSEvent) {
            // iOS repite la tecla por su cuenta mientras siga pulsada.
            guard !event.isARepeat, !event.modifierFlags.contains(.command) else { return }
            if waiting != nil {
                leftWhileWaiting = false
                waiting?.append(event)
            } else if needsKeyboardMatch() { wait(from: event) } else { press(event) }
        }

        private func press(_ event: NSEvent) {
            match(event.modifierFlags)
            keys[event.keyCode] = event
            input?.key(event)
        }

        /// Guarda lo que escribas mientras cambia el idioma y lo envía después, en orden.
        private func wait(from event: NSEvent) {
            waiting = [event]
            leftWhileWaiting = false
            // El iPhone olvida las que estaban pulsadas al cambiar de idioma: se pulsan otra vez con cada tecla.
            match([])
            matchKeyboard { [weak self] in await self?.sendWaiting() }
        }

        private func sendWaiting() async {
            while let next = waiting?.first {
                waiting?.removeFirst()
                if next.type == .keyDown { press(next) } else { lift(next) }
                try? await Task.sleep(for: .milliseconds(12))
            }
            waiting = nil
            if leftWhileWaiting { releaseKeys() }
            match(leftWhileWaiting ? [] : NSEvent.modifierFlags)
        }

        override func keyUp(with event: NSEvent) {
            if waiting != nil { waiting?.append(event) } else { lift(event) }
        }

        private func lift(_ event: NSEvent) {
            if keys.removeValue(forKey: event.keyCode) != nil { input?.key(event) }
        }

        /// ⌘V: el menú Editar llama aquí cuando el teclado es del iPhone.
        @objc func paste(_ sender: Any?) {
            if let text = NSPasteboard.general.string(forType: .string) { onPaste?(text) }
        }

        /// Las teclas ⇧, ⌃ y ⌥ de la izquierda. ⌘ no se envía: sus atajos son los de CuySim.
        override func flagsChanged(with event: NSEvent) {
            // Con ⌘ pulsada, macOS no avisa de que se soltó otra tecla.
            if event.modifierFlags.contains(.command) { releaseKeys() }
            // Cada tecla que espera ya lleva su ⇧.
            guard waiting == nil else { return }
            match(event.modifierFlags)
        }

        /// Se compara también con cada tecla: ⇧ pudo pulsarse antes de tocar la pantalla.
        private func match(_ flags: NSEvent.ModifierFlags) {
            for (flag, usage) in [(NSEvent.ModifierFlags.shift, UInt32(0xE1)), (.control, 0xE0), (.option, 0xE2)]
            where flags.contains(flag) != modifiers.contains(usage) {
                let down = flags.contains(flag)
                if down { modifiers.insert(usage) } else { modifiers.remove(usage) }
                input?.key(usage, down: down)
            }
        }

        override func resignFirstResponder() -> Bool {
            release(droppingKeys: false)
            return true
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            NotificationCenter.default.removeObserver(self)
            if let flagsMonitor { NSEvent.removeMonitor(flagsMonitor) }
            flagsMonitor = nil
            guard let newWindow else { return }
            // ⌥ también cuenta antes de haber tocado la pantalla, cuando el teclado aún es de otro control.
            flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                MainActor.assumeIsolated { self?.hover(event) }
                return event
            }
            // Al cambiar de app, el aviso de tecla soltada llega a la otra.
            NotificationCenter.default.addObserver(self, selector: #selector(windowLeft),
                                                   name: NSWindow.didResignKeyNotification, object: newWindow)
        }

        @objc private func windowLeft() {
            release(droppingKeys: false)
            showDots(nil)
        }

        private func up(_ event: NSEvent) -> NSEvent {
            NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: [], timestamp: event.timestamp,
                             windowNumber: event.windowNumber, context: nil, characters: event.characters ?? "",
                             charactersIgnoringModifiers: event.charactersIgnoringModifiers ?? "", isARepeat: false,
                             keyCode: event.keyCode) ?? event
        }
    }

    /// Un dedo: gris translúcido con borde, para que se vea sobre fondos claros y oscuros.
    private final class Dot: NSView {
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.backgroundColor = CGColor(gray: 0.65, alpha: 0.7)
            layer?.borderColor = CGColor(gray: 0.25, alpha: 0.5)
            layer?.borderWidth = 1
        }
        required init?(coder: NSCoder) { fatalError() }
        override func setFrameSize(_ size: NSSize) {
            super.setFrameSize(size)
            layer?.cornerRadius = size.width / 2
        }
    }
}

enum MacKeyboard {
    /// Idioma del teclado que usas ahora en el Mac, como «en» o «es».
    @MainActor static var language: String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages) else { return nil }
        let languages = Unmanaged<CFArray>.fromOpaque(property).takeUnretainedValue() as? [String]
        return languages?.first.map { String($0.prefix { $0.isLetter }) }
    }
}
