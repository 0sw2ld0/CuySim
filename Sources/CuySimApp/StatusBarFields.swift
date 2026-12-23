import CuySimCore
import SwiftUI

struct StatusBarFields: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TextField(L("Hora", "Time"), text: $model.statusBar.time, prompt: Text(verbatim: "9:41"))
            .onSubmit { model.applyCustomStatusBar() }
        Picker(L("Batería", "Battery"), selection: $model.statusBar.battery) {
            Text(L("En uso", "In use")).tag(StatusBar.Battery.discharging)
            Text(L("Cargando", "Charging")).tag(StatusBar.Battery.charging)
            Text(L("Cargada", "Charged")).tag(StatusBar.Battery.charged)
        }
        LabeledContent(L("Nivel", "Level")) {
            Slider(value: Binding(get: { Double(model.statusBar.batteryLevel) },
                                  set: { model.statusBar.batteryLevel = Int($0.rounded()) }), in: 0...100)
                .labelsHidden()
                .accessibilityLabel(L("Nivel de batería", "Battery level"))
            TextField(L("Nivel de batería", "Battery level"), value: Binding(
                get: { model.statusBar.batteryLevel }, set: { model.statusBar.batteryLevel = min(max($0, 0), 100) }), format: .number)
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(width: 36)
            Text("%")
        }
        Picker(L("Red de datos", "Data network"), selection: $model.statusBar.network) {
            ForEach(StatusBar.Network.allCases, id: \.self) { Text($0.label).tag($0) }
        }
        if model.statusBar.network == .wifi {
            Picker("Wi-Fi", selection: $model.statusBar.wifi) {
                ForEach(StatusBar.Wifi.allCases, id: \.self) { Text(strength($0.rawValue)).tag($0) }
            }
        }
        Picker(L("Cobertura", "Signal"), selection: $model.statusBar.signal) {
            ForEach(StatusBar.Signal.allCases, id: \.self) { Text(strength($0.rawValue)).tag($0) }
        }
        TextField(L("Operador", "Carrier"), text: $model.statusBar.carrier, prompt: Text(L("El del simulador", "Simulator’s own")))
        Text(L("Los iPhone con muesca no muestran el operador en la barra. La hora sigue el formato de 12 o 24 horas del simulador.",
               "iPhones with a notch don’t show the carrier in the bar. The time follows the simulator’s 12 or 24-hour format."))
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Button(L("Aplicar", "Apply")) { model.applyCustomStatusBar() }
    }

    private func strength(_ value: String) -> String {
        switch value {
        case "searching": L("Buscando", "Searching")
        case "failed": L("Sin conexión", "No connection")
        case "none": L("Sin red móvil", "No cellular")
        case "1": L("1 barra", "1 bar")
        default: L("\(value) barras", "\(value) bars")
        }
    }
}

private extension StatusBar.Network {
    var label: String {
        switch self {
        case .wifi: "Wi-Fi"
        case .hide: L("Oculta", "Hidden")
        case .g5UWB: "5G UW"
        case .g5UC: "5G UC"
        default: rawValue.uppercased()
        }
    }
}
