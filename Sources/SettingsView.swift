import AppKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject var preferences: Preferences
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section("Menu bar") {
                ForEach(Module.available) { module in
                    HStack(spacing: 10) {
                        Toggle(isOn: $preferences.settings[module].enabled) {
                            Label { Text(module.title) } icon: {
                                Image(systemName: module.symbol).foregroundStyle(Color(nsColor: NSColor(hex: preferences.settings[module].color)))
                            }
                        }
                        .toggleStyle(.checkbox)
                        Spacer()
                        Picker("Style for \(module.title)", selection: $preferences.settings[module].style) {
                            ForEach(module.styles, id: \.self) { Text($0.title).tag($0) }
                        }
                        .labelsHidden().frame(width: 130)
                        ColorPicker("Color for \(module.title)", selection: color(module), supportsOpacity: false).labelsHidden()
                    }
                }
            }
            Section("Appearance") {
                Toggle("Combine into one menu bar item", isOn: $preferences.settings.combined)
                Toggle("Use colors in the menu bar", isOn: $preferences.settings.colorful)
                Toggle("Color the text too", isOn: $preferences.settings.colorText).disabled(!preferences.settings.colorful)
                Toggle("Show labels", isOn: $preferences.settings.labels)
                Picker("Sensors item shows", selection: $preferences.settings.sensorMetric) {
                    ForEach(SensorMetric.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
            Section("General") {
                Picker("Update every", selection: $preferences.settings.interval) {
                    ForEach([1.0, 2, 3, 5, 10], id: \.self) { Text($0 == 1 ? "1 second" : "\(Int($0)) seconds").tag($0) }
                }
                Picker("Temperature", selection: $preferences.settings.fahrenheit) {
                    Text("Celsius").tag(false)
                    Text("Fahrenheit").tag(true)
                }
                Picker("Network speed", selection: $preferences.settings.bits) {
                    Text("Bytes per second").tag(false)
                    Text("Bits per second").tag(true)
                }
                Toggle("Launch at login", isOn: Binding(get: { launchAtLogin }, set: setLaunchAtLogin))
                if let loginError { Text(loginError).foregroundStyle(.red) }
                HStack {
                    Spacer()
                    Button("Restore Defaults") { preferences.settings = Settings() }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func color(_ module: Module) -> Binding<Color> {
        Binding(get: { Color(nsColor: NSColor(hex: preferences.settings[module].color)) },
                set: { preferences.settings[module].color = NSColor($0).hex })
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch { loginError = error.localizedDescription }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}
