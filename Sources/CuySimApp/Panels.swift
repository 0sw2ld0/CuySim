import CuySimCore
import MapKit
import SwiftUI

struct CapturePanel: View {
    @Environment(AppModel.self) private var model
    @State private var customizesStatusBar = false

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            Form {
                Section(L("Imagen", "Image")) {
                    Toggle(L("Marco del dispositivo", "Device frame"), isOn: $model.framed)
                    Picker(L("Fondo", "Background"), selection: $model.background) {
                        Text(L("Transparente", "Transparent")).tag(FrameBackground.transparent)
                        Text(L("Blanco", "White")).tag(FrameBackground.white)
                        Text(L("Negro", "Black")).tag(FrameBackground.black)
                        Text(L("Degradado", "Gradient")).tag(FrameBackground.gradient)
                    }
                    .disabled(!model.framed && !model.framesVideo)
                    Picker(L("Tamaño", "Size"), selection: $model.storeSize) {
                        Text(L("El de la pantalla", "Same as the screen")).tag(StoreSize?.none)
                        Section("App Store") {
                            ForEach(StoreSize.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
                        }
                    }
                    .disabled(model.isRecording)
                    if model.storeSize != nil {
                        Text(L("Vale también para los videos: \(videoSize) y sin sonido. Deben durar de 15 a 30 segundos. Lo transparente sale blanco.",
                               "Videos use it too: \(videoSize), with no sound. They must last 15 to 30 seconds. Transparent areas turn white."))
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Section {
                    Toggle(L("Mostrar los toques", "Show touches"), isOn: $model.showsTouches).disabled(model.isRecording)
                    Toggle(L("Con marco y fondo", "With frame and background"), isOn: $model.framesVideo).disabled(model.isRecording)
                    Button(L("Recortar un video…", "Trim a Video…")) { model.chooseVideo() }.disabled(model.isRecording)
                } header: { Text("Video") } footer: {
                    Text(L("Marca dónde tocas en CuySim. En el Simulador, solo con el teléfono en vertical.",
                           "Marks where you tap in CuySim. In the Simulator, only with the phone in portrait."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section(L("Simulador", "Simulator")) {
                    LabeledContent(L("Barra de estado", "Status bar")) {
                        Button(L("Limpia (9:41)", "Clean (9:41)")) { model.setStatusBar(StatusBar()) }
                        Button(L("Normal", "Normal")) { model.setStatusBar(nil) }.disabled(!model.statusBarChanged)
                    }
                    Button { customizesStatusBar.toggle() } label: {
                        Label(L("Personalizar la barra", "Customize Status Bar"),
                              systemImage: customizesStatusBar ? "chevron.down" : "chevron.right")
                    }
                    .buttonStyle(.plain)
                    if customizesStatusBar { StatusBarFields() }
                    Picker(L("Apariencia", "Appearance"), selection: Binding(
                        get: { model.isDark }, set: { if let dark = $0 { model.setAppearance(dark: dark) } })) {
                        Text(L("Clara", "Light")).tag(Bool?.some(false))
                        Text(L("Oscura", "Dark")).tag(Bool?.some(true))
                    }
                    .pickerStyle(.segmented)
                    Toggle(L("Escribir con el teclado del Mac", "Type with the Mac’s keyboard"), isOn: $model.matchesKeyboard)
                        .help(L("Al escribir en el iPhone, su teclado pasa al idioma del teclado del Mac. Así los símbolos salen como en tus teclas.",
                                "When you type on the iPhone, its keyboard switches to your Mac’s keyboard language, so symbols match your keys."))
                }
                if let file = model.lastFile { LastCapture(file: file) }
            }
            .formStyle(.grouped)
            .task { await model.watchAppearance() }
            .sheet(item: $model.editedVideo) { VideoEditor(url: $0.url) }
            Divider()
            HStack {
                Button { model.toggleRecording() } label: {
                    if model.isRecording {
                        HStack(spacing: 6) {
                            Image(systemName: "stop.fill")
                            Text(model.recordingStart, style: .timer).monospacedDigit()
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        Label(model.isSavingVideo ? L("Guardando…", "Saving…") : L("Grabar", "Record"),
                              systemImage: "record.circle")
                            .frame(maxWidth: .infinity)
                    }
                }
                .tint(model.isRecording ? .red : nil)
                .disabled(model.isSavingVideo)
                .accessibilityLabel(model.isRecording ? L("Detener grabación", "Stop recording") : L("Grabar video", "Record video"))
                Button { model.capture() } label: {
                    Label(model.isCapturing ? L("Capturando…", "Capturing…") : L("Capturar", "Capture"), systemImage: "camera")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
            .padding()
        }
    }
}

extension CapturePanel {
    private var videoSize: String {
        let size = (model.storeSize ?? .iPhone).videoPortrait
        return "\(Int(size.width)) × \(Int(size.height))"
    }
}

private extension StoreSize {
    var label: String {
        let size = "\(Int(portrait.width)) × \(Int(portrait.height))"
        return switch self {
        case .iPhone: "iPhone · \(size)"
        case .iPhoneLarge: L("iPhone grande · \(size)", "Large iPhone · \(size)")
        case .iPad: "iPad 13″ · \(size)"
        }
    }
}

private struct LastCapture: View {
    @Environment(AppModel.self) private var model
    let file: URL
    @State private var thumbnail: NSImage?

    var body: some View {
        Section(L("Última captura", "Latest Capture")) {
            HStack(spacing: 12) {
                Group {
                    if let thumbnail { Image(nsImage: thumbnail).resizable().scaledToFit() }
                    else { Image(systemName: "film").font(.largeTitle).foregroundStyle(.secondary) }
                }
                .frame(width: 80, height: 110)
                VStack(alignment: .leading, spacing: 8) {
                    Text(file.lastPathComponent).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    HStack {
                        Button(L("Copiar", "Copy")) { model.copyLast() }
                        Button(L("Ver en Finder", "Show in Finder")) {
                            NSWorkspace.shared.activateFileViewerSelecting([file])
                        }
                    }
                    if file.pathExtension == "mp4" {
                        Button(L("Recortar o crear GIF…", "Trim or Make GIF…")) { model.editedVideo = EditedVideo(url: file) }
                    }
                    Text(L("Arrástrala a otra app", "Drag it into another app")).font(.caption).foregroundStyle(.secondary)
                }
            }
            .onDrag { NSItemProvider(contentsOf: file) ?? NSItemProvider() }
        }
        .task(id: file) {
            thumbnail = ["png", "gif"].contains(file.pathExtension) ? NSImage(contentsOf: file) : nil
        }
    }
}

struct ComparePanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            if model.design == nil {
                ContentUnavailableView {
                    Label(L("Sin diseño", "No Design"), systemImage: "square.on.square.dashed")
                } description: {
                    Text(L("Arrastra aquí una imagen o fija la pantalla actual para ver qué cambia.",
                           "Drop an image here, or pin the current screen to see what changes."))
                } actions: {
                    Button(L("Elegir imagen…", "Choose Image…")) { model.chooseDesign() }
                        .buttonStyle(.borderedProminent)
                    Button(L("Fijar pantalla actual", "Pin Current Screen")) { model.pinCurrentScreen() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Form {
                    Section(L("Diseño", "Design")) {
                        Text(model.designName).lineLimit(1).truncationMode(.middle)
                        HStack {
                            Button(L("Cambiar…", "Change…")) { model.chooseDesign() }
                            Button(L("Fijar actual", "Pin Current")) { model.pinCurrentScreen() }
                            Button(L("Quitar", "Remove")) { model.removeDesign() }
                        }
                    }
                    Section(L("Vista", "View")) {
                        Picker(L("Modo", "Mode"), selection: $model.compareMode) {
                            Text(L("Superponer", "Overlay")).tag(CompareMode.overlay)
                            Text(L("Dividir", "Split")).tag(CompareMode.split)
                            Text(L("Diferencia", "Difference")).tag(CompareMode.difference)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        switch model.compareMode {
                        case .overlay: Slider(value: $model.opacity) { Text(L("Opacidad", "Opacity")) }
                        case .split: Slider(value: $model.split) { Text(L("División", "Split")) }
                        case .difference:
                            Toggle(L("Ignorar la barra de estado", "Ignore the status bar"), isOn: $model.ignoreStatusBar)
                            if let error = model.compareError {
                                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                            } else if let comparison = model.comparison {
                                LabeledContent(L("Pantalla distinta", "Screen changed")) {
                                    Text(comparison.changed, format: .percent.precision(.fractionLength(2)))
                                        .font(.title2.weight(.semibold)).monospacedDigit()
                                }
                            } else {
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                }
                .formStyle(.grouped)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            model.loadDesign(url)
            return true
        }
    }
}

struct LocationPanel: View {
    @Environment(AppModel.self) private var model
    @State private var camera = MapCameraPosition.region(MKCoordinateRegion(
        center: .init(latitude: -12.0464, longitude: -77.0428), latitudinalMeters: 6000, longitudinalMeters: 6000))
    @State private var typed = ""

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            MapReader { proxy in
                Map(position: $camera) {
                    if model.locationMode == .point, let point = model.point {
                        Marker(L("Ubicación", "Location"), coordinate: point.map)
                    }
                    if model.locationMode == .route {
                        if model.route.count > 1 {
                            MapPolyline(coordinates: model.route.map(\.map)).stroke(.blue, lineWidth: 4)
                        }
                        if let first = model.route.first {
                            Marker(L("Inicio", "Start"), systemImage: "flag", coordinate: first.map).tint(.green)
                        }
                        if model.route.count > 1, let last = model.route.last {
                            Marker(L("Fin", "End"), systemImage: "flag.checkered", coordinate: last.map)
                        }
                    }
                }
                // Con un ratón no se puede pellizcar.
                .mapControls {
                    MapZoomStepper()
                    MapCompass()
                    MapScaleView()
                }
                .onTapGesture { position in
                    if let c = proxy.convert(position, from: .local),
                       let coordinate = Coordinate(latitude: c.latitude, longitude: c.longitude) {
                        model.mapTapped(coordinate)
                    }
                }
            }
            .frame(minHeight: 200)
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                Picker(L("Modo", "Mode"), selection: $model.locationMode) {
                    Text(L("Punto", "Point")).tag(LocationMode.point)
                    Text(L("Ruta", "Route")).tag(LocationMode.route)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Picker(L("Velocidad", "Speed"), selection: $model.speed) {
                    Text(L("A pie · 5 km/h", "Walking · 5 km/h")).tag(1.4)
                    Text(L("Bici · 18 km/h", "Cycling · 18 km/h")).tag(5.0)
                    Text(L("Auto · 50 km/h", "Driving · 50 km/h")).tag(14.0)
                }
                .disabled(model.routeRunning)
                Group {
                    if model.locationMode == .point { pointControls } else { routeControls }
                }
                .frame(minHeight: 90, alignment: .top)
                Button(L("Volver a la ubicación normal", "Restore Normal Location")) { model.clearLocation() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
    }

    /// Al importar una ruta, el mapa se mueve hasta ella.
    private func importRoute() {
        guard model.importGPX() else { return }
        let rect = MKPolyline(coordinates: model.route.map(\.map), count: model.route.count).boundingMapRect
        camera = .rect(rect.insetBy(dx: -max(rect.width * 0.2, 500), dy: -max(rect.height * 0.2, 500)))
    }

    private var pointControls: some View {
        HStack(alignment: .center, spacing: 16) {
            Joystick().disabled(model.point == nil)
            VStack(alignment: .leading, spacing: 8) {
                Text(model.point == nil
                     ? L("Haz clic en el mapa o escribe unas coordenadas.", "Click the map or type coordinates.")
                     : L("Arrastra el control para moverte.", "Drag the control to move."))
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let point = model.point {
                    Text(point.simctl).font(.callout).monospacedDigit().textSelection(.enabled)
                }
                TextField(L("Coordenadas", "Coordinates"), text: $typed, prompt: Text("-12.0464, -77.0428"))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(goToTyped)
                if !typed.isEmpty, Coordinate(typed) == nil {
                    Text(L("Usa el formato latitud, longitud.", "Use latitude, longitude.")).font(.caption).foregroundStyle(.red)
                }
            }
        }
    }

    private func goToTyped() {
        guard let coordinate = Coordinate(typed) else { return }
        model.setPoint(coordinate)
        camera = .region(MKCoordinateRegion(center: coordinate.map, latitudinalMeters: 3000, longitudinalMeters: 3000))
    }

    private var routeControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.route.isEmpty
                 ? L("Haz clic en el mapa para añadir puntos o importa un GPX.", "Click the map to add points, or import a GPX file.")
                 : L("Puntos: \(model.route.count)", "Points: \(model.route.count)"))
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Button(L("Iniciar ruta", "Start Route")) { model.startRoute() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.route.count < 2 || model.routeRunning)
                Button(L("Importar GPX…", "Import GPX…")) { importRoute() }
                    .disabled(model.routeRunning)
                Button(L("Borrar", "Clear")) { model.route = [] }
                    .disabled(model.route.isEmpty || model.routeRunning)
            }
        }
    }
}

private struct Joystick: View {
    @Environment(AppModel.self) private var model
    @Environment(\.isEnabled) private var isEnabled
    private let radius: CGFloat = 40

    var body: some View {
        Circle()
            .fill(.quaternary)
            .frame(width: radius * 2, height: radius * 2)
            .overlay {
                Circle().fill(isEnabled ? Color.accentColor : .gray).frame(width: 34, height: 34)
                    .offset(x: model.stick.width * radius, y: model.stick.height * radius)
            }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let x = (value.location.x - radius) / radius, y = (value.location.y - radius) / radius
                    let length = max(hypot(x, y), 1)
                    model.moveStick(CGSize(width: x / length, height: y / length))
                }
                .onEnded { _ in model.moveStick(.zero) })
            .accessibilityLabel(L("Joystick de ubicación", "Location joystick"))
    }
}

private extension Coordinate {
    var map: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
}
