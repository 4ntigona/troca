// Ponto de entrada: ciclo de vida SwiftUI com componentes nativos do macOS
// (MenuBarExtra na barra de menu, cena Settings com abas na barra de ferramentas).
import SwiftUI

@main
struct TrocaApp: App {
    @NSApplicationDelegateAdaptor(Core.self) var core

    init() {
        if CommandLine.arguments.contains("--selftest") { selftest(); exit(0) }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContent(core: core)
        } label: {
            MenuBarIcon(core: core)
        }
        Settings {
            SettingsView(app: core)
        }
    }
}

struct MenuBarIcon: View {
    @ObservedObject var core: Core
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Image(systemName: core.config.enabled ? "arrow.left.arrow.right.square" : "pause.rectangle")
            .accessibilityLabel(core.config.enabled ? "troca" : "troca (pausado)")
            // O rótulo é a única view criada na inicialização: daqui sai o `--settings`.
            .task {
                guard CommandLine.arguments.contains("--settings") else { return }
                NSApp.activate()
                openSettings()
            }
    }
}

/// Menu do dia a dia; a configuração fica no painel.
struct MenuContent: View {
    @ObservedObject var core: Core
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Toggle("Ativo", isOn: $core.config.enabled)
        if !core.inputMonitoring {
            Button("Permitir Monitoramento de Entrada…", systemImage: "exclamationmark.triangle") {
                core.openPermissionSettings()
            }
        }
        Divider()
        Menu("Trocar monitor para") {
            ForEach(Input.allCases, id: \.self) { i in Button(i.title) { core.perform(.input(i)) } }
        }
        Menu("Eventos recentes") {
            if core.log.isEmpty { Text("Nenhum") }
            ForEach(Array(core.log.prefix(15).enumerated()), id: \.offset) { Text($0.element) }
        }
        Divider()
        Button("Configurações…") {
            NSApp.activate()  // app de barra de menu: sem isso a janela abre atrás das outras
            openSettings()
        }
        .keyboardShortcut(",")
        Button("Sair") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
