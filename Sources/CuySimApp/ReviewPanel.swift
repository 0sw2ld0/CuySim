import CuySimCore
import SwiftUI

/// Lo último que se leyó de la pantalla.
struct Review {
    let app: String
    /// Lo que mide la pantalla, en puntos.
    let size: CGSize
    let elements: [ScreenElement]
    let issues: [AccessibilityIssue]
}

extension AppModel {
    /// Vuelve a revisar cuando la pantalla cambia y se queda quieta, mientras la pestaña está abierta.
    func watchReview() async {
        var reviewed: CGImage?, previous: CGImage?, waited = 0
        while !Task.isCancelled {
            if let image = live, image !== reviewed || reviewIsStale, let id = selectedID {
                waited += 1
                // Con algo que no para de moverse, se revisa igualmente cada pocos segundos.
                let forced = waited > 8
                if image === previous || forced, await runReview(id, image, forced: forced) {
                    reviewed = image
                    waited = 0
                }
            }
            previous = live
            try? await Task.sleep(for: .milliseconds(350))
        }
    }

    /// `false` si hay que repetirla: lo leído y la captura serían de momentos distintos.
    private func runReview(_ id: String, _ image: CGImage, forced: Bool) async -> Bool {
        let result: Result<(ScreenReading, [AccessibilityIssue]), Error>
        do { result = .success(try await Simctl.audit(id)) } catch { result = .failure(error) }
        guard selectedID == id, hasScreen, !Task.isCancelled, forced || live === image else { return false }
        switch result {
        case .success(let (reading, issues)):
            review = Review(app: reading.app, size: reading.size, elements: reading.visible, issues: issues)
            reviewError = nil
        case .failure(let error):
            review = nil
            reviewError = error.localizedDescription
        }
        if let chosenIssue, review?.issues.contains(where: { $0.id == chosenIssue }) != true { self.chosenIssue = nil }
        reviewIsStale = false
        return true
    }

    /// Estos ajustes también se cambian desde el simulador.
    func watchTextSettings() async {
        while !Task.isCancelled {
            if hasScreen, let id = selectedID {
                if let size = try? await Simctl.textSize(id), selectedID == id, size != textSize { textSize = size }
                if let on = try? await Simctl.increasesContrast(id), selectedID == id, on != highContrast { highContrast = on }
                await refreshTools(id)
            }
            try? await Task.sleep(for: .seconds(4))
        }
    }
}

struct ReviewPanel: View {
    @Environment(AppModel.self) private var model
    @State private var showsAll = false
    private let short = 6

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                if let review = model.review {
                    LabeledContent(review.app.isEmpty ? L("Esta pantalla", "This screen") : review.app) {
                        Text(L("Elementos: \(review.elements.count)", "Elements: \(review.elements.count)")).monospacedDigit()
                    }
                } else if let error = model.reviewError {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                } else {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(L("Leyendo la pantalla…", "Reading the screen…")).foregroundStyle(.secondary)
                    }
                }
                Toggle(L("Numerar en el orden de VoiceOver", "Number in VoiceOver order"), isOn: $model.showsOrder)
            } header: { Text(L("Esta pantalla", "This Screen")) } footer: {
                note(L("Se revisa sola cada vez que cambia. El orden es el que la app le da a iOS; con gestos, VoiceOver puede variar algo.",
                       "It’s checked again each time it changes. The order is the one your app gives iOS; VoiceOver may vary slightly."))
            }
            if let review = model.review { issues(review.issues) }
            Section {
                Picker(L("Daltonismo", "Color blindness"), selection: $model.vision) {
                    ForEach(Vision.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            } header: { Text(L("Ver como", "See As")) } footer: {
                note(L("Cambia los colores en CuySim, también en capturas y videos. El simulador sigue igual.",
                       "It changes the colors in CuySim, including screenshots and videos. The simulator stays the same."))
            }
            Section {
                let sizes = TextSize.allCases
                LabeledContent(L("Tamaño del texto", "Text size")) { Text(model.textSize.label) }
                Slider(value: Binding(
                    get: { Double(sizes.firstIndex(of: model.textSize) ?? 3) },
                    set: { model.setTextSize(sizes[Int($0.rounded())]) }
                ), in: 0...Double(sizes.count - 1), step: 1)
                .labelsHidden()
                .accessibilityLabel(L("Tamaño del texto", "Text size"))
                Toggle(L("Aumentar contraste", "Increase contrast"), isOn: Binding(
                    get: { model.highContrast }, set: { model.setHighContrast($0) }))
                AccessibilityToggles()
            } header: { Text(L("Texto y accesibilidad", "Text and Accessibility")) } footer: {
                note(L("Al invertir los colores, tu app recibe el aviso y CuySim los invierte aquí. La ventana del Simulador no cambia.",
                       "When you invert colors, your app is told and CuySim inverts them here. The Simulator window doesn’t change."))
            }
        }
        .formStyle(.grouped)
        .task(id: model.selectedID) { await model.watchReview() }
        .task(id: model.selectedID) { await model.watchTextSettings() }
        .onDisappear { model.chosenIssue = nil }
    }

    @ViewBuilder private func issues(_ issues: [AccessibilityIssue]) -> some View {
        Section {
            if issues.isEmpty {
                Label(L("Nada que señalar en lo que se ve.", "Nothing to report in what’s on screen."), systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary)
            }
            ForEach(showsAll ? issues : Array(issues.prefix(short))) { issue in
                Button { model.chosenIssue = model.chosenIssue == issue.id ? nil : issue.id } label: { IssueRow(issue: issue, isChosen: model.chosenIssue == issue.id) }
                    .buttonStyle(.plain)
            }
            if issues.count > short {
                Button(showsAll ? L("Mostrar menos", "Show Less") : L("Mostrar los \(issues.count)", "Show All \(issues.count)")) { showsAll.toggle() }
            }
        } header: { Text(issues.isEmpty ? L("Problemas", "Problems") : L("Problemas: \(issues.count)", "Problems: \(issues.count)")) } footer: {
            note(issues.isEmpty
                 ? L("No sustituye a probar la app con VoiceOver.", "This doesn’t replace trying your app with VoiceOver.")
                 : L("Haz clic en uno para verlo en la pantalla. No sustituye a probar la app con VoiceOver.",
                     "Click one to see it on the screen. This doesn’t replace trying your app with VoiceOver."))
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private struct IssueRow: View {
    let issue: AccessibilityIssue
    let isChosen: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: issue.isSerious ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(issue.color)
                .accessibilityLabel(issue.isSerious ? L("Grave", "Serious") : L("Aviso", "Warning"))
            VStack(alignment: .leading, spacing: 2) {
                Text(issue.title)
                Text(issue.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            if isChosen { Image(systemName: "eye.fill").foregroundStyle(Color.accentColor).accessibilityLabel(L("Se ve en la pantalla", "Shown on screen")) }
        }
        .contentShape(Rectangle())
    }
}

extension AccessibilityIssue {
    var color: Color { isSerious ? .red : .orange }

    fileprivate var title: String {
        switch kind {
        case .missingLabel: L("Sin nombre", "No name")
        case .fileNameLabel: L("Se llama como un archivo", "Named like a file")
        case .redundantLabel: L("Dice «botón» en el nombre", "Says “button” in its name")
        case .smallTarget: L("Difícil de tocar", "Hard to tap")
        case .lowContrast: L("Poco contraste", "Low contrast")
        }
    }

    fileprivate var detail: String {
        let name = element.label.isEmpty ? element.identifier.isEmpty ? roleName : "\(roleName) #\(element.identifier)" : quoted(element.label)
        let size = "\(Int(element.frame.width.rounded())) × \(Int(element.frame.height.rounded()))"
        return switch kind {
        case .missingLabel: L("\(name): VoiceOver no puede decir qué es.", "\(name): VoiceOver can’t say what it is.")
        case .fileNameLabel: L("\(name): VoiceOver leerá eso.", "\(name): that’s what VoiceOver will read.")
        case .redundantLabel: L("\(name): VoiceOver lo repite.", "\(name): VoiceOver says it twice.")
        case .smallTarget: L("\(name) mide \(size). Mínimo 28; mejor 44.", "\(name) is \(size). At least 28; 44 is better.")
        case .lowContrast: L("\(name): \(ratio) a 1, aproximado. Debe llegar a 4.5, o a 3 si la letra es grande.",
                             "\(name): about \(ratio) to 1. It should reach 4.5, or 3 for large text.")
        }
    }

    private var ratio: String { String(format: "%.1f", contrast ?? 0) }

    private var roleName: String {
        ["button": L("Botón", "Button"), "image": L("Imagen", "Image"), "field": L("Campo", "Field"), "switch": L("Interruptor", "Switch"),
         "link": L("Enlace", "Link"), "slider": L("Deslizador", "Slider")][element.role] ?? L("Control", "Control")
    }
}

/// Señala sobre la pantalla lo que encontró la revisión. No recibe clics: debajo se sigue usando el iPhone.
struct ReviewOverlay: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let review = model.review, !model.reviewIsStale {
            GeometryReader { geometry in
                let scale = geometry.size.width / review.size.width
                ZStack(alignment: .topLeading) {
                    // Un elemento con dos problemas lleva un solo recuadro, del color más grave.
                    ForEach(Dictionary(grouping: review.issues, by: \.index).values.compactMap { $0.first(where: \.isSerious) ?? $0.first }) { issue in
                        let chosen = review.issues.contains { $0.id == model.chosenIssue && $0.index == issue.index }
                        box(issue.element.frame, scale) {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(issue.color.opacity(chosen ? 0.3 : 0.08))
                                .strokeBorder(issue.color, lineWidth: chosen ? 3 : 1.5)
                        }
                        .opacity(model.chosenIssue == nil || chosen ? 1 : 0.25)
                    }
                    if model.showsOrder {
                        ForEach(Array(review.elements.enumerated()), id: \.offset) { index, element in
                            Text("\(index + 1)")
                                .font(.system(size: 9, weight: .bold)).monospacedDigit().foregroundStyle(.white)
                                .padding(.horizontal, 4).padding(.vertical, 1)
                                .background(Capsule().fill(Color.indigo))
                                .fixedSize()
                                .position(x: max(element.frame.minX * scale, 8), y: max(element.frame.minY * scale, 6))
                        }
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func box(_ frame: CGRect, _ scale: CGFloat, @ViewBuilder _ shape: () -> some View) -> some View {
        let place = frame.insetBy(dx: -2, dy: -2)
        return shape()
            .frame(width: place.width * scale, height: place.height * scale)
            .position(x: place.midX * scale, y: place.midY * scale)
    }
}

/// Recuerda que los colores que se ven no son los de la app, y los devuelve con un clic.
struct LookBadge: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "eye")
            Text([model.vision == .normal ? nil : model.vision.label,
                  model.look.inverted ? L("Colores invertidos", "Inverted colors") : nil].compactMap { $0 }.joined(separator: " · "))
            Button {
                model.vision = .normal
                if model.look.inverted { model.setAccessibility(.invertColors, false) }
            } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Volver a los colores normales", "Restore normal colors"))
        }
        .font(.caption)
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(.regularMaterial, in: Capsule())
        .padding(.bottom, 2)
    }
}

extension Vision {
    var label: String {
        switch self {
        case .normal: L("No", "Off")
        case .protanopia: L("Protanopia (sin rojo)", "Protanopia (no red)")
        case .deuteranopia: L("Deuteranopia (sin verde)", "Deuteranopia (no green)")
        case .tritanopia: L("Tritanopia (sin azul)", "Tritanopia (no blue)")
        case .achromatopsia: L("Acromatopsia (sin colores)", "Achromatopsia (no color)")
        }
    }
}
