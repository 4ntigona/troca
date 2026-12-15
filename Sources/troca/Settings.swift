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
            DevicesTab(app: app).tabItem { Label("Dispositivos", systemImage: "keyboard") }.tag("devices")
            MonitorTab(app: app).tabItem { Label("Monitor", systemImage: "display") }.tag("monitor")
            GeneralTab(app: app).tabItem { Label("Geral", systemImage: "gearshape") }.tag("general")
            EventsTab(app: app).tabItem { Label("Eventos", systemImage: "list.bullet.rectangle") }.tag("events")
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
                    Label("Os irmãos precisam da permissão de Monitoramento de Entrada.", systemImage: "exclamationmark.triangle")
                    Button("Abrir Ajustes do Sistema…") { app.openPermissionSettings() }.glassButton()
                }
            }
            Section {
                if app.knownDevices.isEmpty { Text("Nenhum teclado ou mouse externo encontrado.").foregroundStyle(.secondary) }
                ForEach(app.knownDevices) { d in DeviceRow(app: app, device: d) }
            } header: {
                Text("Teclados e mouses")
            } footer: {
                Text("**Troca o monitor**: quando o dispositivo desconecta ou conecta, roda a ação da aba Monitor.\n**Irmão**: quando um irmão sai deste Mac, os outros vão junto para o mesmo canal Easy-Switch (Logitech).")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section("Irmãos") {
                Toggle("Automático: todo Logitech com Easy-Switch é irmão", isOn: Binding(
                    get: { app.config.autoSiblings }, set: { app.setAutoSiblings($0) }))
                Picker("Mandar irmãos para", selection: $app.config.siblingTarget) {
                    Text(app.autoTarget.map { "Automático (\($0))" } ?? "Automático").tag(String?.none)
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
                    Text("Canal \(hosts.current + 1) de \(hosts.names.count) · " +
                         hosts.names.enumerated().map { "\($0.offset + 1): \($0.element.isEmpty ? "—" : $0.element)" }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                } else if !device.connected {
                    Text("Desconectado").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Toggle("Troca o monitor", isOn: Binding(
                get: { app.config.devices[device.id] != nil },
                set: { app.config.devices[device.id] = $0 ? device.name : nil }))
            if device.id.hasPrefix(logitech) {
                Toggle("Irmão", isOn: Binding(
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
            Section("Quando um dispositivo marcado") {
                ActionPicker(title: "Desconectar", selection: $app.config.onDisconnect, shortcuts: shortcuts)
                ActionPicker(title: "Conectar", selection: $app.config.onConnect, shortcuts: shortcuts)
            }
            Section {
                Toggle("Usar códigos LG (VCP 0xF4)", isOn: $app.config.lgCodes)
                LabeledContent("Testar agora") {
                    HStack {
                        ForEach(Input.allCases, id: \.self) { i in Button(i.title) { app.perform(.input(i)) }.glassButton() }
                    }
                }
            } header: {
                Text("Monitor (DDC)")
            } footer: {
                Text("Muitos monitores LG ignoram o comando padrão de entrada (VCP 0x60) e usam um próprio. Se o teste não trocar a entrada, mude esta opção.")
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
    let title: String
    @Binding var selection: Action?
    let shortcuts: [String]

    var body: some View {
        Picker(title, selection: $selection) {
            Text("Nada").tag(Action?.none)
            Section("Entrada do monitor") {
                ForEach(Input.allCases, id: \.self) { Text($0.title).tag(Optional(Action.input($0))) }
            }
            Section("Atalho") {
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

    var body: some View {
        Form {
            Toggle("Ativo", isOn: $app.config.enabled)
            Toggle("Iniciar com o macOS", isOn: $login)
                .onChange(of: login) { _, on in
                    do { try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() }
                    catch { app.note("login item: \(error.localizedDescription)") }
                    login = SMAppService.mainApp.status == .enabled
                }
            LabeledContent("Monitoramento de Entrada") {
                if app.inputMonitoring { Text("permitido").foregroundStyle(.secondary) }
                else { Button("Permitir…") { app.openPermissionSettings() }.glassButton() }
            }
            LabeledContent("Versão", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")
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
                Button("Copiar") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(app.log.joined(separator: "\n"), forType: .string)
                }
                .glassButton()
                Button("Mostrar arquivo de log") { NSWorkspace.shared.activateFileViewerSelecting([logFile]) }
                    .glassButton()
            }
            .padding([.horizontal, .bottom])
        }
    }
}
