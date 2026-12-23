import CuySimCore
import SwiftUI

/// Ventana aparte, para ver la app mientras cambias sus datos.
struct DefaultsWindow: View {
    static let id = "defaults"

    struct Target: Equatable { let udid: String, app: SimApp }

    struct Draft: Equatable {
        /// Lo guardado cuando se empezó a editar; nil si la clave es nueva.
        var original: DefaultsEntry?
        var key = ""
        var type = DefaultsType.string
        var text = ""

        init() {}
        init(_ entry: DefaultsEntry) { (original, key, type, text) = (entry, entry.key, entry.type, entry.text) }
        var changed: Bool { original == nil || original?.type != type || original?.text != text }
    }

    @Environment(AppModel.self) private var model
    @State private var domains: [DefaultsDomain] = []
    @State private var domain: DefaultsDomain?
    @State private var entries: [DefaultsEntry]?
    @State private var search = ""
    @State private var selection: String?
    @State private var draft: Draft?
    @State private var deleting: Draft?
    @State private var error: String?
    @State private var saved = false
    @State private var busy = false

    private var target: Target? {
        guard model.selected?.isBooted == true, let udid = model.selectedID, let app = model.targetApp else { return nil }
        return Target(udid: udid, app: app)
    }

    private var visible: [DefaultsEntry] {
        let all = entries ?? []
        guard !search.isEmpty else { return all }
        return all.filter { $0.key.localizedCaseInsensitiveContains(search) || $0.text.localizedCaseInsensitiveContains(search)
            || $0.summary.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if target == nil {
                ContentUnavailableView(L("Elige una app", "Choose an App"), systemImage: "tray",
                                       description: Text(L("Enciende un simulador y elige tu app en la pestaña App.",
                                                           "Boot a simulator and choose your app in the App tab.")))
            } else {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        source.padding(10)
                        Divider()
                        list.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(minWidth: 360)
                    Divider()
                    detail.frame(width: 340).frame(maxHeight: .infinity)
                }
                Divider()
                footer
            }
        }
        .frame(minWidth: 720, minHeight: 380)
        .searchable(text: $search, prompt: L("Clave o valor", "Key or value"))
        .toolbar {
            ToolbarItem {
                Button(L("Nueva clave", "New Key"), systemImage: "plus") {
                    selection = nil
                    start(Draft())
                }
                .disabled(domain == nil)
            }
        }
        .task(id: target) { await watch() }
        .onChange(of: selection) {
            // Al guardar una clave nueva se selecciona sola: ya está abierta.
            guard let entry = entries?.first(where: { $0.key == selection }), draft?.original?.key != selection else { return }
            start(Draft(entry))
        }
        .onChange(of: draft?.text) { error = nil }
        .confirmationDialog(
            L("¿Eliminar «\(deleting?.key ?? "")»?", "Delete “\(deleting?.key ?? "")”?"),
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting
        ) { draft in
            Button(L("Eliminar", "Delete"), role: .destructive) { delete(draft) }
            Button(L("Cancelar", "Cancel"), role: .cancel) {}
        } message: { _ in
            Text(L("La app dejará de encontrar este valor. No se puede deshacer.",
                   "The app will no longer find this value. This can’t be undone."))
        }
    }

    private var source: some View {
        HStack {
            Picker(L("App", "App"), selection: Binding(get: { model.targetID }, set: { model.chooseApp($0) })) {
                ForEach(model.apps) { Text($0.name).tag(Optional($0.bundleID)) }
            }
            .fixedSize()
            if domains.count > 1 {
                Picker(L("Origen", "Source"), selection: Binding(get: { domain }, set: { choose($0) })) {
                    ForEach(domains) { Text($0.isGroup ? L("Grupo: \($0.name)", "Group: \($0.name)") : L("La app", "The app")).tag(Optional($0)) }
                }
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var list: some View {
        if entries == nil {
            if let error { ContentUnavailableView(L("No se pueden leer", "Can’t Read"), systemImage: "exclamationmark.triangle", description: Text(error)) }
            else { ProgressView() }
        } else if visible.isEmpty {
            if search.isEmpty {
                ContentUnavailableView(L("No hay datos guardados", "No Saved Data"), systemImage: "tray",
                                       description: Text(L("Esta app todavía no ha guardado nada en UserDefaults.",
                                                           "This app hasn’t saved anything in UserDefaults yet.")))
            } else { ContentUnavailableView.search(text: search) }
        } else {
            Table(visible, selection: $selection) {
                TableColumn(L("Clave", "Key")) { Text($0.key).help($0.key) }
                TableColumn(L("Tipo", "Type")) { Text($0.type.label).foregroundStyle(.secondary) }.width(min: 60, ideal: 80, max: 100)
                TableColumn(L("Valor", "Value")) { Text($0.summary).lineLimit(1).help($0.summary) }
            }
        }
    }

    @ViewBuilder private var detail: some View {
        if let current = draft {
            let draft = Binding(get: { self.draft ?? current }, set: { self.draft = $0 })
            VStack(alignment: .leading, spacing: 12) {
                if current.original == nil {
                    TextField(L("Nombre de la clave", "Key name"), text: draft.key)
                } else {
                    Text(current.key).font(.headline).textSelection(.enabled).lineLimit(3)
                }
                Picker(L("Tipo", "Type"), selection: Binding(get: { current.type }, set: { change(to: $0) })) {
                    ForEach(DefaultsType.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                ValueField(type: current.type, text: draft.text)
                if let error { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
                HStack {
                    if current.original != nil {
                        Button(L("Eliminar…", "Delete…"), role: .destructive) { deleting = current }
                    }
                    Spacer()
                    if current.changed {
                        Button(L("Descartar", "Discard")) { start(current.original.map { Draft($0) }) }
                    }
                    Button(L("Guardar", "Save")) { save(current) }
                        .keyboardShortcut("s")
                        .buttonStyle(.borderedProminent)
                        .disabled(!current.changed || current.key.isEmpty)
                }
                .disabled(busy)
                Spacer(minLength: 0)
            }
            .padding()
        } else {
            Text(L("Elige una clave para verla o cambiarla.", "Choose a key to view or change it."))
                .foregroundStyle(.secondary).padding()
        }
    }

    private var footer: some View {
        HStack {
            if saved {
                Label(L("Guardado. La app ya lee el valor nuevo; si su pantalla no cambia, reábrela.",
                        "Saved. The app already reads the new value; if its screen doesn’t change, reopen it."),
                      systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Text(L("Lo que guardes llega a la app al momento, pero quizá tengas que reabrirla para verlo.",
                       "What you save reaches the app right away, but you may need to reopen it to see it."))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(L("Reabrir la app", "Reopen App")) { reopen() }.disabled(busy)
        }
        .font(.callout)
        .padding(10)
    }

    // MARK: - Acciones

    /// Relee cada pocos segundos, para ver también lo que cambia la app.
    private func watch() async {
        (domains, domain, entries, selection, draft, error, saved) = ([], nil, nil, nil, nil, nil, false)
        while target == nil, !Task.isCancelled {
            await model.refreshApps()
            try? await Task.sleep(for: .seconds(2))
        }
        guard let target else { return }
        while !Task.isCancelled {
            if domains.isEmpty {
                do {
                    let found = try await Simctl.defaultsDomains(target.udid, target.app.bundleID)
                    guard !Task.isCancelled else { return }
                    domains = found
                    domain = found.first
                } catch { self.error = error.localizedDescription }
            }
            if !busy { await reload(target) }
            try? await Task.sleep(for: .seconds(3))
        }
    }

    private func reload(_ target: Target) async {
        guard let domain else { return }
        do {
            let found = try await Simctl.defaults(target.udid, domain)
            guard !Task.isCancelled, self.target == target, self.domain == domain else { return }
            if found != entries { entries = found }
            // Lo que estés escribiendo no se pisa.
            if let current = draft, let original = current.original, !current.changed {
                let fresh = found.first { $0.key == original.key }
                if fresh != original { draft = fresh.map { Draft($0) } }
            }
        } catch { if entries == nil, !Task.isCancelled { self.error = error.localizedDescription } }
    }

    private func choose(_ new: DefaultsDomain?) {
        guard let target, new != domain else { return }
        (domain, entries, selection, draft, error, saved) = (new, nil, nil, nil, nil, false)
        Task { await reload(target) }
    }

    private func start(_ new: Draft?) { (draft, error, saved) = (new, nil, false) }

    private func change(to type: DefaultsType) {
        guard var current = draft, type != current.type else { return }
        // Vuelve al valor guardado si recuperas su tipo; si no, se conserva el texto cuando sirve.
        if let original = current.original, original.type == type { current.text = original.text }
        else if !DefaultsValue.isValid(type, current.text) || type == .array || type == .dictionary {
            current.text = DefaultsValue.initialText(type)
        }
        current.type = type
        draft = current
    }

    private func save(_ current: Draft) {
        if current.original == nil, entries?.contains(where: { $0.key == current.key }) == true {
            error = L("Esa clave ya existe. Elígela en la lista para cambiarla.", "That key already exists. Choose it in the list to change it.")
            return
        }
        change { target, domain in
            try await Simctl.setDefault(target.udid, domain, key: current.key, type: current.type, text: current.text)
        } then: {
            let entry = entries?.first { $0.key == current.key }
            draft = entry.map { Draft($0) }
            selection = current.key
            saved = true
        }
    }

    private func delete(_ current: Draft) {
        change { target, domain in
            try await Simctl.deleteDefault(target.udid, domain, key: current.key)
        } then: { (selection, draft) = (nil, nil) }
    }

    private func reopen() {
        guard let app = target?.app else { return }
        change { target, _ in
            try? await Simctl.terminate(target.udid, app.bundleID)
            try await Simctl.launch(target.udid, app.bundleID)
        } then: { saved = false }
    }

    private func change(_ action: @escaping (Target, DefaultsDomain) async throws -> Void, then: @escaping () -> Void) {
        guard let target, let domain else { return }
        busy = true
        (error, saved) = (nil, false)
        Task {
            defer { busy = false }
            do {
                try await action(target, domain)
                await reload(target)
                if self.target == target, self.domain == domain { then() }
            } catch {
                if draft == nil { model.report(error) } else { self.error = error.localizedDescription }
            }
        }
    }
}

private struct ValueField: View {
    let type: DefaultsType
    @Binding var text: String

    var body: some View {
        switch type {
        case .boolean:
            Picker(L("Valor", "Value"), selection: $text) {
                Text("true").tag("true")
                Text("false").tag("false")
            }
            .pickerStyle(.segmented)
        case .integer, .real:
            TextField(L("Valor", "Value"), text: $text)
        case .date:
            TextField(L("Valor", "Value"), text: $text, prompt: Text(verbatim: "2026-12-31T23:59:00Z"))
            if let date = try? Date(text, strategy: .iso8601) {
                Text(L("En tu hora: ", "Your time: ") + date.formatted(date: .long, time: .standard))
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .string, .data, .array, .dictionary:
            TextEditor(text: $text)
                .font(type == .string ? .body : .system(.callout, design: .monospaced))
                .frame(minHeight: 90, maxHeight: 260)
                .overlay { RoundedRectangle(cornerRadius: 4).stroke(.separator) }
                .accessibilityLabel(L("Valor", "Value"))
            if let hint { Text(hint).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private var hint: String? {
        switch type {
        case .data: L("Bytes en hexadecimal.", "Bytes in hexadecimal.")
        case .array, .dictionary: L("XML de plist, para no perder el tipo de cada valor.", "Plist XML, so each value keeps its type.")
        default: nil
        }
    }
}

private extension DefaultsType {
    var label: String {
        switch self {
        case .string: L("Texto", "String")
        case .integer: L("Entero", "Integer")
        case .real: L("Decimal", "Decimal")
        case .boolean: L("Sí o no", "Boolean")
        case .date: L("Fecha", "Date")
        case .data: L("Datos", "Data")
        case .array: L("Lista", "Array")
        case .dictionary: L("Diccionario", "Dictionary")
        }
    }
}
