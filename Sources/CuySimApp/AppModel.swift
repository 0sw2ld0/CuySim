import AppKit
import CuySimCore
import SwiftUI

enum PanelTab: Hashable { case capture, compare, measure, review, location, app }
enum CompareMode: Hashable { case overlay, split, difference }
enum LocationMode: Hashable { case point, route }

@MainActor
@Observable
final class AppModel {
    // Simulador
    var devices: [Device] = []
    var selectedID: String? { didSet { if oldValue != selectedID { deviceChanged() } } }
    private(set) var live: CGImage?
    /// `live` con los colores de `look`, o `nil` si son los normales.
    private(set) var styled: CGImage?
    @ObservationIgnored private var styling = false
    /// Cómo está girado lo que se ve.
    private(set) var orientation = ScreenOrientation.portrait
    /// La última posición que pidió CuySim: una app que solo funciona en vertical no la refleja.
    @ObservationIgnored private var turned: ScreenOrientation?
    /// Forma de la pantalla: sus esquinas y su muesca son transparentes.
    private(set) var screenShape: CGImage?
    /// Aparte de `live`, para que los paneles no se redibujen con cada fotograma.
    private(set) var hasScreen = false
    /// Para tocar y escribir desde CuySim. `nil` si este Xcode no lo permite.
    private(set) var input: TouchInput?
    var liveError: String?
    var loaded = false
    var booting = false
    var error: String?
    var tab = PanelTab.capture

    // Captura
    var framed = true
    var background = FrameBackground.gradient
    /// Medidas de App Store, para capturas y videos.
    var storeSize: StoreSize?
    var framesVideo = UserDefaults.standard.bool(forKey: "frameVideo") {
        didSet { UserDefaults.standard.set(framesVideo, forKey: "frameVideo") }
    }
    /// La barra de estado del simulador no es la normal.
    var statusBarChanged = false
    var statusBar = UserDefaults.standard.data(forKey: "statusBar")
        .flatMap { try? JSONDecoder().decode(StatusBar.self, from: $0) } ?? StatusBar()
    var editedVideo: EditedVideo?
    var lastFile: URL?
    var isCapturing = false
    var isRecording = false
    var isSavingVideo = false
    var recordingStart = Date()
    private var recorder: Recorder?
    var showsTouches = UserDefaults.standard.object(forKey: "touches") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showsTouches, forKey: "touches") }
    }
    private var touchMonitor: TouchMonitor?
    @ObservationIgnored private var videoFinish: VideoFinish?

    // Comparar
    var design: CGImage?
    var designName = ""
    var compareMode = CompareMode.overlay
    var opacity = 0.5
    var split = 0.5
    var ignoreStatusBar = true
    var comparison: Comparison?
    var compareError: String?

    // Medir
    var showsRulers = true
    var showsGrid = false
    var gridSize = 8
    var measurement: CuySimCore.Measurement?
    var colors: [PixelColor] = []
    /// Píxeles por punto.
    private(set) var screenScale: CGFloat = 3

    // Revisar
    var vision = Vision.normal { didSet { restyle() } }
    var review: Review?
    var reviewError: String?
    /// Tocaste la pantalla después de revisarla: los recuadros ya no están en su sitio.
    var reviewIsStale = false
    var showsOrder = false
    /// El problema elegido en la lista, que se destaca en la pantalla.
    var chosenIssue: String?

    // Ubicación
    var locationMode = LocationMode.point
    var point: Coordinate?
    var route: [Coordinate] = []
    var speed = 1.4
    var routeRunning = false
    var stick = CGSize.zero
    private var stickTask: Task<Void, Never>?

    // App
    var apps: [SimApp] = []
    var targetID: String?
    var notice: String?
    var pushTitle = ""
    var pushBody = L("Hola desde CuySim", "Hello from CuySim")
    var pushUsesJSON = false
    var pushJSON = ""
    var link = ""
    var recentLinks = UserDefaults.standard.stringArray(forKey: "links") ?? []
    var permission = Permission.location
    var textSize = TextSize.large
    var highContrast = false
    var accessibility: Set<AccessibilitySetting> = [] { didSet { if accessibility != oldValue { restyle() } } }
    var slowAnimations = false
    @ObservationIgnored var toolsVersion = 0
    var launchLanguage = LaunchLanguage.simulator
    var launchTimeZone: String?
    /// Idiomas a los que está traducida la app elegida.
    var appLanguages: [String] = []
    /// `nil` mientras no se sabe.
    var isDark: Bool?
    /// Al escribir desde CuySim, el teclado del iPhone usa el idioma del teclado del Mac.
    var matchesKeyboard = UserDefaults.standard.object(forKey: "matchKeyboard") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(matchesKeyboard, forKey: "matchKeyboard")
            if !matchesKeyboard { restoreKeyboards() }
        }
    }
    /// Idioma que puso CuySim en cada simulador desde que se abrió.
    @ObservationIgnored private var matchedKeyboards: [String: String] = [:]
    @ObservationIgnored private var keyboardChange: Task<Void, Never>?
    @ObservationIgnored private var keyboardChanges = 0
    /// Teclado que tenía cada simulador antes de cambiarlo. En disco, por si CuySim se cierra de golpe.
    @ObservationIgnored private var keyboardNotes = AppModel.savedKeyboardNotes() {
        didSet {
            guard keyboardNotes != oldValue else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(keyboardNotes), forKey: "keyboardNotes")
            UserDefaults.standard.synchronize()
        }
    }
    /// Ya intentados desde que se encendieron. Si uno falla, se repite al cabo de un rato.
    @ObservationIgnored private var recoveredKeyboards: Set<String> = []
    @ObservationIgnored private var quitting = false
    @ObservationIgnored private var changingAppearance = false

    var selected: Device? { devices.first { $0.udid == selectedID } }

    // MARK: - Vista en vivo

    @ObservationIgnored private var loop: Task<Void, Never>?

    /// Sigue aunque cierres la ventana: el menú de la barra y los atajos dependen de esto.
    func start() {
        if loop == nil { loop = Task { await runLoop() } }
    }

    private func runLoop() async {
        async let listing: Void = listLoop()
        async let comparing: Void = compareLoop()
        await LiveFeed().run(
            device: { self.selected?.isBooted == true ? self.selectedID : nil },
            // La ventana suele estar a la vista mientras se usa el Simulador: lo que cuenta es
            // si se ve, no si la app está activa.
            pace: { NSApp.occlusionState.contains(.visible) ? .visible : .hidden },
            onFrame: { id, image, orientation in self.show(image, orientation, from: id) },
            onError: { _, error in
                self.clearScreen()
                self.liveError = error.localizedDescription
            })
        _ = await (listing, comparing)
    }

    private func listLoop() async {
        while !Task.isCancelled {
            await refreshDevices()
            // Si falla la imagen, quizá se apagó: el listado lo confirma antes.
            try? await Task.sleep(for: .seconds(liveError == nil ? 3 : 1))
        }
    }

    private func show(_ image: CGImage, _ orientation: ScreenOrientation, from id: String) {
        let first = live == nil
        let resized = live.map { $0.width != image.width || $0.height != image.height } ?? true || orientation != self.orientation
        live = image
        if self.orientation != orientation { self.orientation = orientation }
        restyle()
        if !hasScreen { hasScreen = true }
        if liveError != nil { liveError = nil }
        if resized {
            screenShape = nil
            measurement = nil
            if input == nil { input = TouchInput(id) }
            input?.orientation = orientation
            // Los colores invertidos se notan en cualquier pestaña.
            if first { Task { await refreshTools(id) } }
            // Mientras se consulta la ficha del modelo: los iPhone con pantalla de más de 1000 px son 3x.
            let tall = Double(max(image.width, image.height)) / Double(min(image.width, image.height)) > 1.7
            screenScale = tall && min(image.width, image.height) > 1000 ? 3 : 2
            let device = selected
            Task {
                if let device, let scale = try? await Simctl.screenScale(device), selectedID == id { screenScale = scale }
            }
            Task {
                if let shot = try? await Simctl.screenshot(id), selectedID == id { screenShape = shot }
            }
        }
    }

    /// Lo que cambia CuySim de los colores. Al comparar y al medir se ven los de verdad.
    var look: Look { Look(vision: vision, inverted: accessibility.contains(.invertColors)) }
    var showsLook: Bool { !look.isNormal && tab != .compare && tab != .measure }

    /// Fuera del hilo principal. Si llegan imágenes mientras tanto, solo cuenta la última.
    private func restyle() {
        let look = look
        guard !look.isNormal, let image = live else { return styled = nil }
        guard !styling else { return }
        styling = true
        Task {
            let result = await Task.detached { try? look.apply(image) }.value
            styling = false
            // Pudo cambiar de simulador o de colores.
            if live != nil, self.look == look { styled = result }
            if live !== image || self.look != look { restyle() }
        }
    }

    private func clearScreen() {
        live = nil
        styled = nil
        orientation = .portrait
        review = nil
        reviewError = nil
        chosenIssue = nil
        screenShape = nil
        input = nil
        hasScreen = false
    }

    private func refreshDevices() async {
        do {
            let current = try await Simctl.devices()
            if current != devices { devices = current }
            if selected?.isBooted != true {
                if hasScreen { clearScreen() }
                // Los encendidos van primero. Si elegiste uno apagado, se respeta para poder encenderlo.
                if selected == nil {
                    let last = UserDefaults.standard.string(forKey: "device")
                    selectedID = (devices.first { $0.udid == last } ?? devices.first)?.udid
                }
            }
        } catch { report(error) }
        if !loaded { loaded = true }
        recoverKeyboards()
    }

    private func deviceChanged() {
        if let selectedID { UserDefaults.standard.set(selectedID, forKey: "device") }
        clearScreen()
        liveError = nil
        comparison = nil
        measurement = nil
        statusBarChanged = false
        isDark = nil
        apps = []
        targetID = nil
        routeRunning = false
        turned = nil
        accessibility = []
        moveStick(.zero)
        // Otra sesión, o esta app antes de cerrarse, pudo dejar la barra modificada.
        guard let id = selectedID, selected?.isBooted == true else { return }
        Task {
            if let active = try? await Simctl.hasStatusBarOverride(id), selectedID == id { statusBarChanged = active }
        }
    }

    func boot() {
        guard let id = selectedID else { return }
        booting = true
        Task {
            do { try await Simctl.boot(id) } catch { report(error) }
            await refreshDevices()
            booting = false
        }
    }

    // MARK: - El teléfono

    func turn(left: Bool) {
        let isPad = selected?.type?.contains("iPad") == true
        // Si la app giró por su cuenta, se parte de lo que se ve.
        let from = turned.map { orientation == .portrait || orientation == $0 ? $0 : orientation } ?? orientation
        let next = from.turned(left: left, isPad: isPad)
        turned = next
        reviewIsStale = true
        perform { try await Simctl.rotate($0, to: next) }
    }

    func shake() { perform { try await Simctl.shake($0) } }
    func simulateMemoryWarning() { perform { try await Simctl.simulateMemoryWarning($0) } }
    func press(_ key: TouchInput.Key) {
        guard let input else { return }
        perform { _ in try await input.press(key) }
    }

    func toggleAppearance() {
        guard let id = selectedID else { return }
        Task {
            // Puede que nadie haya mirado aún cuál está activa.
            let dark = if let isDark { isDark } else { (try? await Simctl.isDark(id)) == true }
            if selectedID == id { setAppearance(dark: !dark) }
        }
    }

    /// Con una grabación en marcha se perdería el video.
    var canShutDown: Bool { !isRecording && !isSavingVideo }
    var others: [Device] { devices.filter { $0.isBooted && $0.udid != selectedID } }

    func shutDown() {
        perform { id in
            try await Simctl.shutdown(id)
            await self.refreshDevices()
        }
    }

    func shutDownOthers() {
        let others = others
        perform { _ in
            for device in others { try await Simctl.shutdown(device.udid) }
            await self.refreshDevices()
        }
    }

    func report(_ error: Error) { self.error = error.localizedDescription }

    func perform(_ action: @escaping (String) async throws -> Void) {
        guard let id = selectedID else { return }
        Task { do { try await action(id) } catch { report(error) } }
    }

    // MARK: - Captura

    /// Con `nil`, la barra vuelve a la normalidad.
    func setStatusBar(_ bar: StatusBar?) {
        perform { id in
            try await Simctl.setStatusBar(id, bar)
            if self.selectedID == id { self.statusBarChanged = bar != nil }
        }
    }

    /// Un botón no quita el foco al campo: sin esto, un número recién escrito no contaría.
    static func finishTyping() { NSApp.windows.forEach { $0.makeFirstResponder(nil) } }

    func applyCustomStatusBar() {
        Self.finishTyping()
        UserDefaults.standard.set(try? JSONEncoder().encode(statusBar), forKey: "statusBar")
        setStatusBar(statusBar)
    }

    func setAppearance(dark: Bool) {
        guard let id = selectedID, dark != isDark else { return }
        isDark = dark
        changingAppearance = true
        Task {
            do { try await Simctl.setAppearance(id, dark: dark) } catch { report(error) }
            changingAppearance = false
        }
    }

    /// Se repite mientras la pestaña está abierta: también se cambia desde el Simulador o desde Ajustes.
    func watchAppearance() async {
        while !Task.isCancelled {
            if hasScreen, !changingAppearance, let id = selectedID {
                let before = isDark
                let now = try? await Simctl.isDark(id)
                // Si elegiste otra mientras se leía, la lectura ya es vieja.
                if selectedID == id, !changingAppearance, isDark == before, now != before { isDark = now }
            }
            try? await Task.sleep(for: .seconds(isDark == nil ? 1 : 3))
        }
    }

    func newFile(_ ext: String) throws -> URL {
        let folder = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CuySim")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss.SSS"
        return folder.appendingPathComponent("CuySim \(formatter.string(from: Date())).\(ext)")
    }

    func capture() {
        guard !isCapturing else { return }
        let frame = framed, background = background, size = storeSize, look = look
        isCapturing = true
        perform { id in
            defer { self.isCapturing = false }
            // App Store Connect quiere la pantalla entera, sin esquinas recortadas.
            let shot = try await Simctl.screenshot(id, corners: frame || size == nil)
            let data = try await Task.detached {
                let shot = try look.apply(shot)
                if frame { return try ImageFile.png(Frame.render(shot, background: background, size: size)) }
                return try ImageFile.png(size.map { try Frame.fit(shot, size: $0, background: .black) } ?? shot)
            }.value
            let url = try self.newFile("png")
            try data.write(to: url)
            self.lastFile = url
        }
    }

    func toggleRecording() {
        if isRecording {
            guard let recorder else { return }
            isRecording = false
            isSavingVideo = true
            Task {
                let monitor = touchMonitor
                touchMonitor = nil
                monitor?.stop()
                do {
                    try await recorder.stop()
                    if var finish = videoFinish {
                        if let monitor, let start = recorder.startTime { finish.touches = monitor.touches.map { $0.shifted(by: -start) } }
                        try await finish.apply(to: recorder.url)
                    }
                } catch { report(error) }
                if FileManager.default.fileExists(atPath: recorder.url.path) { lastFile = recorder.url }
                self.recorder = nil
                isSavingVideo = false
            }
        } else if let id = selectedID, recorder == nil {
            do {
                recorder = try Recorder(udid: id, url: newFile("mp4"))
                recordingStart = Date()
                isRecording = true
                // Lo elegido al empezar: así el video no cambia a mitad.
                var finish = VideoFinish(screenWidth: CGFloat(live?.width ?? 1206) / screenScale)
                finish.orientation = orientation
                finish.look = look
                finish.frame = framesVideo ? background : nil
                finish.size = storeSize
                finish.shape = screenShape
                videoFinish = finish
                if showsTouches, let device = selected {
                    let monitor = TouchMonitor()
                    touchMonitor = monitor
                    Task {
                        monitor.window = try? await Simctl.window(device, showsBezels: TouchMonitor.showsBezels)
                    }
                }
            } catch { report(error) }
        }
    }

    func touched(_ phase: TouchInput.Phase, at point: CGPoint, time: TimeInterval) {
        touchMonitor?.add(phase, at: point, time: time)
        if tab == .review, !reviewIsStale { reviewIsStale = true }
    }

    func paste(_ text: String) {
        guard let input else { return }
        perform { try await input.type(text, on: $0) }
    }

    // MARK: - Teclado

    /// Hay que llamar a `matchKeyboard` antes de enviar la siguiente tecla.
    var needsKeyboardMatch: Bool {
        if keyboardChanges > 0 { return true }
        return needsKeyboardMatch(for: selectedID)
    }

    private func needsKeyboardMatch(for id: String?) -> Bool {
        guard matchesKeyboard, !quitting, let id, id == selectedID, let language = MacKeyboard.language else { return false }
        return matchedKeyboards[id] != language
    }

    /// Sin esto, con el iPhone en español y el Mac en inglés, «@» sale como «"».
    /// `type` envía lo que esperaba, antes de que empiece otro cambio.
    func matchKeyboard(then type: @escaping @MainActor () async -> Void) {
        let id = selectedID
        changeKeyboard { [self] in
            if needsKeyboardMatch(for: id), let id, let device = selected, let language = MacKeyboard.language {
                // Si no se sabe qué teclado tenía, no se cambia: no se podría devolver.
                if let state = await Simctl.keyboardState(device, limit: .seconds(2)) {
                    let previous = keyboardNotes[id]
                    let plan = KeyboardNote.plan(language, over: state, previous: previous)
                    // Antes de cambiarlo: si CuySim falla a mitad, el apunte ya está en disco.
                    keyboardNotes[id] = plan.note
                    switch await Simctl.setKeyboard(id, plan.keyboard) {
                    case true?: try? await Task.sleep(for: .milliseconds(700))
                    case false?: keyboardNotes[id] = previous
                    case nil: break
                    }
                }
                // Si este Xcode no lo permite, no se insiste con cada tecla.
                matchedKeyboards[id] = language
            }
            await type()
        }
    }

    private static func savedKeyboardNotes() -> [String: KeyboardNote] {
        UserDefaults.standard.data(forKey: "keyboardNotes").flatMap { try? JSONDecoder().decode([String: KeyboardNote].self, from: $0) } ?? [:]
    }

    /// Simuladores encendidos que siguen con el teclado que puso CuySim.
    private var changedKeyboards: [String] {
        devices.filter { $0.isBooted && keyboardNotes[$0.udid]?.isRestored == false }.map(\.udid)
    }

    private func restoreKeyboards() {
        changeKeyboard { [self] in
            guard !matchesKeyboard else { return }
            matchedKeyboards = [:]
            await returnKeyboards(changedKeyboards)
        }
    }

    /// Lo que quedó sin devolver porque CuySim se cerró de golpe o el simulador estaba apagado.
    private func recoverKeyboards() {
        for device in devices {
            let id = device.udid
            if !device.isBooted {
                matchedKeyboards[id] = nil
                recoveredKeyboards.remove(id)
            } else if let note = keyboardNotes[id], matchedKeyboards[id] == nil, recoveredKeyboards.insert(id).inserted {
                Task {
                    // Ya devuelto: solo falta borrar el apunte, y eso no hace esperar a lo que escribas.
                    if note.isRestored { return await forgetSettled([id]) }
                    // Recién encendido, iOS aún no atiende el cambio.
                    guard (try? await Simctl.waitUntilReady(id)) != nil else { return }
                    changeKeyboard { [self] in
                        if matchedKeyboards[id] == nil { await returnKeyboards([id]) }
                        guard keyboardNotes[id]?.isRestored == false else { return }
                        Task {
                            try? await Task.sleep(for: .seconds(30))
                            recoveredKeyboards.remove(id)
                        }
                    }
                }
            }
        }
    }

    /// Si uno no responde, su apunte se queda para la próxima vez.
    private func returnKeyboards(_ ids: [String]) async {
        await updateNotes(ids) { id, note, state in
            // Elegiste otro teclado en el iPhone: se respeta.
            if note.isSuperseded(by: state) { return nil }
            return await Simctl.setKeyboard(id, note.original) == true ? note.restored() : note
        }
        // Al salir no se espera: el apunte ya consta como devuelto y se borra la próxima vez.
        guard !quitting else { return }
        // El cambio tarda en aplicarse: lo que escribas mientras tanto espera.
        try? await Task.sleep(for: .milliseconds(700))
        // iOS lo apunta unos segundos después.
        Task {
            try? await Task.sleep(for: .seconds(4))
            await forgetSettled(ids)
        }
    }

    private func forgetSettled(_ ids: [String]) async {
        await updateNotes(ids) { _, note, state in note.isSettled(by: state) ? nil : note }
    }

    private func updateNotes(_ ids: [String], _ update: @escaping @Sendable (String, KeyboardNote, KeyboardState) async -> KeyboardNote?) async {
        let notes = keyboardNotes, quitting = quitting
        await withTaskGroup(of: (String, KeyboardNote?)?.self) { group in
            for device in devices where ids.contains(device.udid) {
                let id = device.udid
                guard let note = notes[id] else { continue }
                group.addTask {
                    guard let state = await Simctl.keyboardState(device, limit: .seconds(quitting ? 1 : 5)) else { return nil }
                    return (id, await update(id, note, state))
                }
            }
            for await result in group {
                // Mientras tanto pudiste escribir otra vez: ese apunte es más nuevo.
                if let (id, note) = result, keyboardNotes[id] == notes[id] { keyboardNotes[id] = note }
            }
        }
    }

    /// De uno en uno: si apagas el interruptor a mitad de un cambio, el iPhone y `matchedKeyboards` no se contradicen.
    private func changeKeyboard(_ change: @escaping @MainActor () async -> Void) {
        let previous = keyboardChange
        keyboardChanges += 1
        keyboardChange = Task {
            await previous?.value
            await change()
            keyboardChanges -= 1
        }
    }

    // MARK: - Salir

    /// Cierra el video y devuelve los teclados. `done` se llama siempre, como mucho en `limit` segundos.
    /// `false` si no hay nada que esperar.
    func finishBeforeQuitting(limit: TimeInterval = 2.5, done: @escaping @MainActor () -> Void) -> Bool {
        stopRecordingNow()
        guard !quitting else { return true }
        guard keyboardChanges > 0 || !changedKeyboards.isEmpty else { return false }
        quitting = true
        var finished = false
        let finish: @MainActor () -> Void = {
            if !finished { finished = true; done() }
        }
        changeKeyboard { [self] in
            await returnKeyboards(changedKeyboards)
            finish()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + limit) { MainActor.assumeIsolated(finish) }
        return true
    }

    func stopRecordingNow() { recorder?.stopBlocking() }

    func copyLast() {
        guard let lastFile else { return }
        NSPasteboard.general.clearContents()
        if lastFile.pathExtension == "png", let image = NSImage(contentsOf: lastFile) {
            NSPasteboard.general.writeObjects([image])
        } else {
            NSPasteboard.general.writeObjects([lastFile as NSURL])
        }
    }

    // MARK: - Comparar

    func chooseDesign() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        if panel.runModal() == .OK, let url = panel.url { loadDesign(url) }
    }

    func loadDesign(_ url: URL) {
        do {
            setDesign(try ImageFile.decode(Data(contentsOf: url)), name: url.lastPathComponent)
        } catch { report(error) }
    }

    func pinCurrentScreen() {
        perform { id in
            self.setDesign(try await Simctl.screenshot(id), name: L("Pantalla fijada", "Pinned screen"))
        }
    }

    private func setDesign(_ image: CGImage, name: String) {
        design = image
        designName = name
        comparison = nil
        compareError = nil
    }

    func removeDesign() {
        design = nil
        comparison = nil
        compareError = nil
    }

    /// La diferencia se calcula con capturas PNG exactas, solo cuando algo ha cambiado.
    private func compareLoop() async {
        var last: (live: CGImage?, design: CGImage?, ignore: Bool) = (nil, nil, false)
        while !Task.isCancelled {
            if tab == .compare, compareMode == .difference, let id = selectedID, let live, let design,
               live !== last.live || design !== last.design || ignoreStatusBar != last.ignore || comparison == nil && compareError == nil {
                last = (live, design, ignoreStatusBar)
                if let shot = try? await Simctl.screenshot(id), selectedID == id { await compare(shot, with: design) }
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private func compare(_ live: CGImage, with design: CGImage) async {
        // La barra de estado ocupa más en un iPhone vertical que en un iPad o en horizontal.
        let tall = Double(live.height) / Double(live.width) > 1.7
        let top = ignoreStatusBar ? (tall ? 0.072 : 0.03) : 0
        let result = await Task.detached { Result { try Compare.run(live, design: design, ignoreTop: top) } }.value
        guard self.design === design else { return }
        switch result {
        case .success(let value): comparison = value; compareError = nil
        case .failure(let error): comparison = nil; compareError = error.localizedDescription
        }
    }

    // MARK: - Medir

    /// Guarda un color, el más reciente primero y sin repetir.
    func keep(_ color: PixelColor) {
        colors = Array(([color] + colors.filter { $0 != color }).prefix(8))
    }

    // MARK: - Ubicación

    func mapTapped(_ coordinate: Coordinate) {
        if locationMode == .point { setPoint(coordinate) } else if !routeRunning { route.append(coordinate) }
    }

    func setPoint(_ coordinate: Coordinate) {
        point = coordinate
        perform { id in
            try await Simctl.setLocation(id, coordinate)
            self.routeRunning = false
        }
    }

    /// El joystick mueve el punto una vez por segundo mientras se mantiene desplazado.
    func moveStick(_ value: CGSize) {
        stick = value
        if value == .zero {
            stickTask?.cancel()
            stickTask = nil
        } else if stickTask == nil {
            stickTask = Task {
                while !Task.isCancelled {
                    if let point {
                        setPoint(point.moved(east: stick.width * speed, north: -stick.height * speed))
                    }
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        }
    }

    func startRoute() {
        let route = route, speed = speed
        perform { id in
            try await Simctl.startRoute(id, route, speed: speed)
            self.routeRunning = true
        }
    }

    func clearLocation() {
        moveStick(.zero)
        perform { id in
            try await Simctl.clearLocation(id)
            self.routeRunning = false
        }
    }

    func importGPX() -> Bool {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "gpx") ?? .xml]
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        do {
            route = try GPX.parse(Data(contentsOf: url))
            locationMode = .route
            return true
        } catch {
            report(error)
            return false
        }
    }
}
