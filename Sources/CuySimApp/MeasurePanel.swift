import CuySimCore
import SwiftUI

struct MeasurePanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Text(L("Mueve el puntero por la pantalla para ver el color. Haz clic para guardarlo o arrastra para medir.",
                       "Move the pointer over the screen to see the color. Click to keep it, or drag to measure."))
                    .foregroundStyle(.secondary)
            }
            Section(L("Guías", "Guides")) {
                Toggle(L("Reglas", "Rulers"), isOn: $model.showsRulers)
                Toggle(L("Cuadrícula", "Grid"), isOn: $model.showsGrid)
                Picker(L("Tamaño de celda", "Cell size"), selection: $model.gridSize) {
                    ForEach([4, 8, 10, 16, 20, 24, 32], id: \.self) { Text("\($0) pt").tag($0) }
                }
                .disabled(!model.showsGrid)
            }
            Section(L("Medida", "Measurement")) {
                if let area = model.measurement {
                    LabeledContent(L("Tamaño", "Size")) {
                        Text("\(points(area.width)) × \(points(area.height)) pt").font(.title3.weight(.semibold)).monospacedDigit()
                    }
                    LabeledContent(L("Posición", "Position")) {
                        Text("x \(points(area.x)), y \(points(area.y))").monospacedDigit()
                    }
                    Button(L("Quitar medida", "Clear Measurement")) { model.measurement = nil }
                } else {
                    Text(L("Arrastra sobre la pantalla.", "Drag over the screen.")).foregroundStyle(.secondary)
                }
            }
            Section(L("Colores", "Colors")) {
                if model.colors.isEmpty {
                    Text(L("Haz clic en la pantalla para guardar un color.", "Click the screen to keep a color."))
                        .foregroundStyle(.secondary)
                }
                ForEach(model.colors, id: \.self) { color in
                    HStack {
                        RoundedRectangle(cornerRadius: 5).fill(color.view)
                            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.secondary.opacity(0.5)) }
                            .frame(width: 26, height: 26)
                        Text(color.hex).monospaced().textSelection(.enabled)
                        Spacer()
                        Menu(L("Copiar", "Copy")) {
                            Button("Hex · \(color.hex)") { copy(color.hex) }
                            Button("SwiftUI") { copy(color.swiftUI) }
                            Button("UIKit") { copy(color.uiKit) }
                        }
                        .fixedSize()
                    }
                }
                if !model.colors.isEmpty {
                    Button(L("Borrar colores", "Clear Colors")) { model.colors = [] }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func points(_ pixels: Int) -> String { Points.text(pixels, scale: model.screenScale) }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// Va encima de la pantalla en la pestaña Medir.
struct MeasureOverlay: View {
    @Environment(AppModel.self) private var model
    let image: CGImage
    @State private var hover: CGPoint?
    @State private var dragging = false

    private let line = Color(red: 1, green: 0.18, blue: 0.45)

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            /// Puntos de la ventana por cada píxel de la pantalla.
            let ratio = size.width / CGFloat(image.width)
            ZStack(alignment: .topLeading) {
                if model.showsGrid {
                    grid(step: CGFloat(model.gridSize) * model.screenScale * ratio)
                        .mask {
                            // Sin esto, la cuadrícula asoma por las esquinas redondeadas.
                            if let shape = model.screenShape { Image(decorative: shape, scale: 1).resizable() } else { Rectangle() }
                        }
                }
                if let area = model.measurement { measured(area, ratio: ratio, size: size) }
                if let hover, !dragging { probe(at: hover, ratio: ratio, size: size) }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .overlay(alignment: .topLeading) {
                if model.showsRulers {
                    ZStack(alignment: .topLeading) {
                        ruler(horizontal: true, step: model.screenScale * ratio)
                            .frame(width: size.width, height: 18).offset(y: -20)
                        ruler(horizontal: false, step: model.screenScale * ratio)
                            .frame(width: 18, height: size.height).offset(x: -20)
                    }
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let point) = phase { hover = point } else { hover = nil }
            }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard hypot(value.translation.width, value.translation.height) > 3 else { return }
                    dragging = true
                    model.measurement = CuySimCore.Measurement(
                        from: pixel(value.startLocation, ratio), to: pixel(value.location, ratio),
                        screenWidth: image.width, screenHeight: image.height)
                }
                .onEnded { value in
                    if !dragging {
                        let (x, y) = pixel(value.location, ratio)
                        if let color = PixelColor(image, x: x, y: y) { model.keep(color) }
                    }
                    dragging = false
                    hover = value.location
                })
        }
    }

    private func pixel(_ point: CGPoint, _ ratio: CGFloat) -> (x: Int, y: Int) {
        (Int((point.x / ratio).rounded(.down)), Int((point.y / ratio).rounded(.down)))
    }

    private func grid(step: CGFloat) -> some View {
        Canvas { context, size in
            guard step > 1.5 else { return }
            var path = Path()
            for x in stride(from: step, to: size.width, by: step) {
                path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height))
            }
            for y in stride(from: step, to: size.height, by: step) {
                path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(path, with: .color(line.opacity(0.45)), lineWidth: 0.5)
        }
        .allowsHitTesting(false)
    }

    /// Marca cada 10 puntos; más larga y con número cada 50.
    private func ruler(horizontal: Bool, step: CGFloat) -> some View {
        Canvas { context, size in
            let length = horizontal ? size.width : size.height
            for value in stride(from: 0, through: Int(length / step), by: 10) {
                let at = CGFloat(value) * step, major = value % 50 == 0
                let tick: CGFloat = major ? 7 : 4
                var path = Path()
                path.move(to: horizontal ? CGPoint(x: at, y: 18) : CGPoint(x: 18, y: at))
                path.addLine(to: horizontal ? CGPoint(x: at, y: 18 - tick) : CGPoint(x: 18 - tick, y: at))
                context.stroke(path, with: .color(.secondary), lineWidth: 1)
                guard major else { continue }
                let label = context.resolve(Text("\(value)").font(.system(size: 8)).foregroundStyle(.secondary))
                if horizontal {
                    context.draw(label, at: CGPoint(x: at, y: 5))
                } else {
                    var turned = context
                    turned.translateBy(x: 5, y: at)
                    turned.rotate(by: .degrees(-90))
                    turned.draw(label, at: .zero)
                }
            }
            if let hover {
                var path = Path()
                path.move(to: horizontal ? CGPoint(x: hover.x, y: 0) : CGPoint(x: 0, y: hover.y))
                path.addLine(to: horizontal ? CGPoint(x: hover.x, y: 18) : CGPoint(x: 18, y: hover.y))
                context.stroke(path, with: .color(line), lineWidth: 1)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func measured(_ area: CuySimCore.Measurement, ratio: CGFloat, size: CGSize) -> some View {
        let rect = CGRect(x: CGFloat(area.x) * ratio, y: CGFloat(area.y) * ratio,
                          width: CGFloat(area.width) * ratio, height: CGFloat(area.height) * ratio)
        let label = "\(Points.text(area.width, scale: model.screenScale)) × \(Points.text(area.height, scale: model.screenScale))"
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(line.opacity(0.15)).overlay { Rectangle().strokeBorder(line, lineWidth: 1) }
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
            Text(label)
                .font(.caption.weight(.semibold)).monospacedDigit()
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(line, in: Capsule()).foregroundStyle(.white)
                .fixedSize()
                .position(x: min(max(rect.midX, 40), size.width - 40),
                          y: rect.maxY + 14 < size.height ? rect.maxY + 14 : rect.minY - 14)
        }
        .allowsHitTesting(false)
    }

    /// Lupa con los píxeles de alrededor, el color y la posición.
    @ViewBuilder private func probe(at point: CGPoint, ratio: CGFloat, size: CGSize) -> some View {
        let (x, y) = pixel(point, ratio)
        if let color = PixelColor(image, x: x, y: y) {
            let radius = 5, cell: CGFloat = 8, side = CGFloat(radius * 2 + 1) * cell
            VStack(spacing: 4) {
                Canvas { context, _ in
                    // En los bordes, la zona recortada es menor: se dibuja en su sitio.
                    let zone = CGRect(x: x - radius, y: y - radius, width: radius * 2 + 1, height: radius * 2 + 1)
                        .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
                    if let crop = image.cropping(to: zone) {
                        context.draw(Image(decorative: crop, scale: 1).interpolation(.none), in: CGRect(
                            x: (zone.minX - CGFloat(x - radius)) * cell, y: (zone.minY - CGFloat(y - radius)) * cell,
                            width: zone.width * cell, height: zone.height * cell))
                    }
                    let center = CGRect(x: CGFloat(radius) * cell, y: CGFloat(radius) * cell, width: cell, height: cell)
                    context.stroke(Path(center.insetBy(dx: -1, dy: -1)), with: .color(.black), lineWidth: 1)
                    context.stroke(Path(center), with: .color(.white), lineWidth: 1)
                }
                .frame(width: side, height: side)
                .background(.black)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                Text(color.hex).font(.caption.weight(.semibold)).monospaced()
                Text("x \(Points.text(x, scale: model.screenScale)), y \(Points.text(y, scale: model.screenScale))")
                    .font(.caption2).monospacedDigit()
            }
            .padding(6)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .shadow(radius: 4)
            .fixedSize()
            // Se pasa al otro lado cerca de los bordes para no tapar el puntero ni salirse.
            .position(x: point.x + (point.x + 125 < size.width ? 70 : -70),
                      y: min(max(point.y + (point.y + 160 < size.height ? 80 : -80), 70), size.height - 70))
            .allowsHitTesting(false)
        }
    }
}

extension PixelColor {
    var view: Color { Color(.sRGB, red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255) }
}
