import CuySimCore
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 0) {
            ScreenView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .underPageBackgroundColor))
            Divider()
            VStack(spacing: 0) {
                Picker(L("Sección", "Section"), selection: $model.tab) {
                    Text(L("Captura", "Capture")).tag(PanelTab.capture)
                    Text(L("Comparar", "Compare")).tag(PanelTab.compare)
                    Text(L("Medir", "Measure")).tag(PanelTab.measure)
                    Text(L("Revisar", "Review")).tag(PanelTab.review)
                    Text(L("Ubicación", "Location")).tag(PanelTab.location)
                    Text("App").tag(PanelTab.app)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding()
                Divider()
                Group {
                    switch model.tab {
                    case .capture: CapturePanel()
                    case .compare: ComparePanel()
                    case .measure: MeasurePanel()
                    case .review: ReviewPanel()
                    case .location: LocationPanel()
                    case .app: AppPanel()
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
                .disabled(!model.hasScreen && !model.isRecording)
            }
            .frame(width: 420)
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker(L("Simulador", "Simulator"), selection: $model.selectedID) {
                    ForEach(model.devices) { device in
                        Text("\(device.isBooted ? "● " : "")\(device.name) · \(device.runtime)")
                            .tag(Optional(device.udid))
                    }
                }
                .frame(minWidth: 260)
                .disabled(model.isRecording || model.isSavingVideo)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { model.turn(left: true) } label: { Label(GlobalAction.turnLeft.label, systemImage: "rotate.left") }
                    .help(GlobalAction.turnLeft.label)
                    .disabled(!model.hasScreen)
                Button { model.turn(left: false) } label: { Label(GlobalAction.turnRight.label, systemImage: "rotate.right") }
                    .help(GlobalAction.turnRight.label)
                    .disabled(!model.hasScreen)
                Menu { PhoneCommands(model: model) } label: { Label(L("Más acciones", "More Actions"), systemImage: "ellipsis.circle") }
                    .help(L("Agitar, avisar de poca memoria, apagar…", "Shake, memory warning, shut down…"))
            }
        }
        .alert(L("No se pudo completar", "Couldn’t Complete"), isPresented: Binding(
            get: { model.error != nil }, set: { if !$0 { model.error = nil } }
        )) {
            Button(L("Aceptar", "OK")) {}
        } message: { Text(model.error ?? "") }
    }
}

struct ScreenView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let live = model.live {
            let design = model.tab == .compare ? model.design : nil
            Color.clear
                .overlay {
                    ZStack {
                        if design != nil, model.compareMode == .difference, let comparison = model.comparison {
                            picture(comparison.image)
                        } else {
                            picture(model.showsLook ? model.styled ?? live : live)
                        }
                        if let design, model.compareMode != .difference { compared(design) }
                    }
                    .mask {
                        if let shape = model.screenShape { picture(shape) } else { Rectangle() }
                    }
                    .aspectRatio(CGFloat(live.width) / CGFloat(live.height), contentMode: .fit)
                    .overlay {
                        if model.tab == .measure {
                            MeasureOverlay(image: live)
                        } else if design == nil, let input = model.input {
                            TouchPad(input: input, onTouch: model.touched, onPaste: model.paste,
                                     needsKeyboardMatch: { model.needsKeyboardMatch }, matchKeyboard: model.matchKeyboard)
                        }
                    }
                    .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
                    .overlay { if model.tab == .review { ReviewOverlay() } }
                }
                .padding(28)
                .accessibilityElement()
                .accessibilityLabel(L("Pantalla de \(model.selected?.name ?? "")", "Screen of \(model.selected?.name ?? "")"))
                .overlay(alignment: .bottom) { if model.showsLook { LookBadge() } }
        } else if !model.loaded || model.booting {
            ProgressView(model.booting ? L("Encendiendo…", "Booting…") : L("Buscando simuladores…", "Looking for simulators…"))
        } else if model.devices.isEmpty {
            ContentUnavailableView(
                L("No hay simuladores", "No Simulators"), systemImage: "iphone.slash",
                description: Text(L("Crea uno en Xcode, en Window ▸ Devices and Simulators.",
                                    "Create one in Xcode, under Window ▸ Devices and Simulators.")))
        } else if model.selected?.isBooted == true {
            if let error = model.liveError {
                ContentUnavailableView(L("No se puede leer la pantalla", "Can’t Read the Screen"),
                                       systemImage: "exclamationmark.triangle", description: Text(error))
            } else {
                ProgressView(L("Leyendo la pantalla…", "Reading the screen…"))
            }
        } else {
            ContentUnavailableView {
                Label(L("El simulador está apagado", "The Simulator Is Off"), systemImage: "iphone")
            } description: {
                Text(model.selected?.name ?? "")
            } actions: {
                Button(L("Encender", "Boot")) { model.boot() }.buttonStyle(.borderedProminent)
            }
        }
    }

    private func picture(_ image: CGImage) -> some View {
        Image(decorative: image, scale: 1).resizable().interpolation(.high)
    }

    @ViewBuilder private func compared(_ design: CGImage) -> some View {
        if model.compareMode == .overlay {
            picture(design).opacity(model.opacity)
        } else {
            GeometryReader { geometry in
                let x = geometry.size.width * model.split
                picture(design)
                    .mask(alignment: .trailing) { Rectangle().frame(width: geometry.size.width - x) }
                Rectangle().fill(Color.accentColor)
                    .frame(width: 3)
                    .overlay {
                        Image(systemName: "arrow.left.and.right.circle.fill")
                            .font(.title).foregroundStyle(.white, Color.accentColor)
                    }
                    .contentShape(Rectangle().inset(by: -12))
                    .position(x: x, y: geometry.size.height / 2)
                    .gesture(DragGesture(coordinateSpace: .named("split")).onChanged {
                        model.split = min(max($0.location.x / geometry.size.width, 0), 1)
                    })
            }
            .coordinateSpace(.named("split"))
        }
    }
}
