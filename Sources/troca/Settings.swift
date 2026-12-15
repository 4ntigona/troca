// Painel de configurações: uma única lista de dispositivos (gatilho do monitor + irmão),
// ações do monitor, geral e eventos. Lê e grava direto no App (ObservableObject).
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject var app: Core
    // `--settings <aba>` abre direto numa aba (usado para conferir o painel).
    @State private var tab = CommandLine.arguments.drop { $0 != "--settings" }.dropFirst().first ?? "devices"

    var body: some View {
        TabView(selection: $tab) {
            DevicesTab(app: app).tabItem { Label("Devices", systemImage: "keyboard") }.tag("devices")
            MonitorTab(app: app).tabItem { Label("Display", systemImage: "display") }.tag("monitor")
            GeneralTab(app: app).tabItem { Label("General", systemImage: "gearshape") }.tag("general")
            EventsTab(app: app).tabItem { Label("Events", systemImage: "list.bullet.rectangle") }.tag("events")
        }
        .frame(width: 600, height: 540)
    }
}

extension View {
    /// Liquid Glass nos botões soltos (macOS 26+); antes disso, o estilo com borda padrão.
    @ViewBuilder func glassButton() -> some View {
        if #available(macOS 26, *) { buttonStyle(.glass) } else { buttonStyle(.bordered) }
    }
}

struct DevicesTab: View {
    @ObservedObject var app: Core

    var body: some View {
        Form {
            if !app.inputMonitoring {
                Section {
                    Label("Siblings need the Input Monitoring permission.", systemImage: "exclamationmark.triangle")
                    Button("Open System Settings…") { app.openPermissionSettings() }.glassButton()
                }
            }
            Section {
                if app.knownDevices.isEmpty { Text("No external keyboard or mouse found.").foregroundStyle(.secondary) }
                ForEach(app.knownDevices) { d in DeviceRow(app: app, device: d) }
            } header: {
                Text("Keyboards and Mice")
            } footer: {
                Text("**Switches display**: when the device disconnects or connects, runs the action from the Display tab.\n**Sibling**: when a sibling leaves this Mac, the others follow it to the same Easy-Switch channel (Logitech).")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section("Siblings") {
                Toggle("Automatic: every Logitech device with Easy-Switch is a sibling", isOn: Binding(
                    get: { app.config.autoSiblings }, set: { app.setAutoSiblings($0) }))
                Picker("Send siblings to", selection: $app.config.siblingTarget) {
                    Group { if let t = app.autoTarget { Text("Automatic (\(t))") } else { Text("Automatic") } }.tag(String?.none)
                    ForEach(app.siblingTargets, id: \.self) { Text($0).tag(Optional($0)) }
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct DeviceRow: View {
    @ObservedObject var app: Core
    let device: Core.KnownDevice

    var body: some View {
        let hosts = app.hosts[device.id]
        HStack(alignment: .firstTextBaseline) {
            Circle().fill(device.connected ? .green : .secondary.opacity(0.4)).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                if let hosts {
                    let list = hosts.names.enumerated().map { "\($0.offset + 1): \($0.element.isEmpty ? "—" : $0.element)" }.joined(separator: " · ")
                    Text("Channel \(hosts.current + 1) of \(hosts.names.count) · \(list)")
                        .font(.caption).foregroundStyle(.secondary)
                } else if !device.connected {
                    Text("Disconnected").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Toggle("Switches display", isOn: Binding(
                get: { app.config.devices[device.id] != nil },
                set: { app.config.devices[device.id] = $0 ? device.name : nil }))
            if device.id.hasPrefix(logitech) {
                Toggle("Sibling", isOn: Binding(
                    get: { app.siblingKeys.contains(device.id) },
                    set: { app.setSibling(device.id, $0) }))
            }
        }
        .toggleStyle(.checkbox)
    }
}

struct MonitorTab: View {
    @ObservedObject var app: Core
    @State private var shortcuts: [String] = []

    var body: some View {
        Form {
            Section("When a marked device") {
                ActionPicker(title: "Disconnects", selection: $app.config.onDisconnect, shortcuts: shortcuts)
                ActionPicker(title: "Connects", selection: $app.config.onConnect, shortcuts: shortcuts)
            }
            Section {
                Toggle("Use LG codes (VCP 0xF4)", isOn: $app.config.lgCodes)
                LabeledContent("Test now") {
                    HStack {
                        ForEach(Input.allCases, id: \.self) { i in Button(i.title) { app.perform(.input(i)) }.glassButton() }
                    }
                }
            } header: {
                Text("Display (DDC)")
            } footer: {
                Text("Many LG displays ignore the standard input command (VCP 0x60) and use their own. If the test doesn’t switch the input, change this option.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .task { shortcuts = await Task.detached { Core.shortcutNames() }.value }
    }
}

struct ActionPicker: View {
    let title: LocalizedStringKey
    @Binding var selection: Action?
    let shortcuts: [String]

    var body: some View {
        Picker(title, selection: $selection) {
            Text("Nothing").tag(Action?.none)
            Section("Display Input") {
                ForEach(Input.allCases, id: \.self) { Text($0.title).tag(Optional(Action.input($0))) }
            }
            Section("Shortcut") {
                ForEach(shortcuts, id: \.self) { Text($0).tag(Optional(Action.shortcut($0))) }
                // Atalho salvo que não existe mais continua aparecendo, para não sumir da seleção.
                if case .shortcut(let s) = selection, !shortcuts.contains(s) {
                    Text(s).tag(Optional(Action.shortcut(s)))
                }
            }
        }
    }
}

struct GeneralTab: View {
    @ObservedObject var app: Core
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var language = AppLanguage.current
    @State private var languageChanged = false

    var body: some View {
        Form {
            Toggle("Enabled", isOn: $app.config.enabled)
            Toggle("Launch at login", isOn: $login)
                .onChange(of: login) { _, on in
                    do { try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() }
                    catch { app.note(String(localized: "Login item: \(error.localizedDescription)")) }
                    login = SMAppService.mainApp.status == .enabled
                }
            Picker("Language", selection: $language) {
                Text("System Default").tag("")
                ForEach(AppLanguage.available, id: \.self) { Text(AppLanguage.name($0)).tag($0) }
            }
            .onChange(of: language) { _, id in
                AppLanguage.current = id
                languageChanged = true
            }
            if languageChanged {
                HStack {
                    Spacer()
                    Button("Relaunch to Apply") { AppLanguage.relaunch() }.glassButton()
                }
            }
            LabeledContent("Input Monitoring") {
                if app.inputMonitoring { Text("Allowed").foregroundStyle(.secondary) }
                else { Button("Allow…") { app.openPermissionSettings() }.glassButton() }
            }
            LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")
        }
        .formStyle(.grouped)
    }
}

struct EventsTab: View {
    @ObservedObject var app: Core

    var body: some View {
        VStack(alignment: .leading) {
            List(Array(app.log.enumerated()), id: \.offset) { Text($0.element).font(.system(.callout, design: .monospaced)) }
                .frame(maxHeight: .infinity)
            HStack {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(app.log.joined(separator: "\n"), forType: .string)
                }
                .glassButton()
                Button("Show Log File") { NSWorkspace.shared.activateFileViewerSelecting([logFile]) }
                    .glassButton()
            }
            .padding([.horizontal, .bottom])
        }
    }
}

/// Idioma só deste app: a mesma chave `AppleLanguages` que Ajustes do Sistema → Idioma e Região →
/// Aplicativos grava no domínio do app. Vazio = seguir o sistema. Vale a partir da próxima abertura.
enum AppLanguage {
    /// `localizations` junta as pastas .lproj com o CFBundleLocalizations do Info.plist: cada idioma vem duas vezes.
    static var available: [String] { Set(Bundle.main.localizations).subtracting(["Base"]).sorted() }

    static var current: String {
        get {
            let domain = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:]
            return (domain["AppleLanguages"] as? [String])?.first ?? ""
        }
        set {
            if newValue.isEmpty { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
            else { UserDefaults.standard.set([newValue], forKey: "AppleLanguages") }
        }
    }

    /// Nome de cada idioma nele mesmo ("English", "Português (Brasil)"), como no macOS.
    static func name(_ id: String) -> String {
        let n = Locale(identifier: id).localizedString(forIdentifier: id) ?? id
        return n.prefix(1).uppercased() + n.dropFirst()
    }

    static func relaunch() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}
