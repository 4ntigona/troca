// troca — troca a entrada do monitor (ou roda um atalho) quando um teclado/mouse conecta ou desconecta.
// Mesma ideia do gatilho "Devices" do Shortery: IOHIDManager observando todos os HID,
// debounce por dispositivo, silêncio na inicialização e no sono, cooldown por direção.
import AppKit
import IOKit.hid
import ServiceManagement
import SwiftUI

final class ActionItem: NSMenuItem {
    let handler: () -> Void
    init(_ title: String, checked: Bool = false, _ handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        state = checked ? .on : .off
    }
    required init(coder: NSCoder) { fatalError() }
    @objc func fire() { handler() }
}

let logFile = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/troca.log")

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate, ObservableObject {
    let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    @Published var config = Config.load() { didSet { config.save(); refreshIcon() } }
    var manager: IOHIDManager!
    @Published var refs: [IOHIDDevice: Device] = [:]
    var names: [String: String] = [:]
    var lastFire: [Bool: Date] = [:]
    @Published var hosts: [String: Hosts] = [:]       // canais Easy-Switch de cada Logitech conectado
    var sentAway: [String: Date] = [:]     // irmãos que o próprio troca mandou embora
    @Published var log: [String] = []
    lazy var engine = Engine(settle: settleDelay, muteAllUntil: Date() + startupMute) { [unowned self] in
        self.changed($0, connected: $1, muted: $2)
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        config.save()  // grava a migração da v0.0.1 na primeira execução
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
        refreshIcon()
        startHID()
        // HID++ (irmãos) exige Monitoramento de Entrada; a detecção de conexão funciona sem.
        if !inputMonitoring { IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) }
        if CommandLine.arguments.contains("--settings") { openSettings() }
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [unowned self] _ in
            engine.muteDisconnectUntil = .distantFuture
            note("dormindo")
        }
        nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [unowned self] _ in
            engine.muteDisconnectUntil = Date() + wakeMute
            note("acordou")
        }
    }

    var inputMonitoring: Bool { IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted }

    func refreshIcon() {
        let img = NSImage(systemSymbolName: "arrow.left.arrow.right.square", accessibilityDescription: "troca")
        img?.isTemplate = true
        status.button?.image = img
        status.button?.appearsDisabled = !config.enabled
    }

    func startHID() {
        manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { ctx, _, _, d in
            Unmanaged<App>.fromOpaque(ctx!).takeUnretainedValue().hid(d, added: true)
        }, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { ctx, _, _, d in
            Unmanaged<App>.fromOpaque(ctx!).takeUnretainedValue().hid(d, added: false)
        }, ctx)
        IOHIDManagerSetDeviceMatching(manager, nil)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let r = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        if r != kIOReturnSuccess { note("IOHIDManagerOpen falhou: \(r)") }
    }

    func hid(_ d: IOHIDDevice, added: Bool) {
        // Na remoção usamos o que foi lido na conexão; as propriedades podem já ter sumido.
        guard let dev = added ? hidDevice(d) : refs.removeValue(forKey: d) else { return }
        if added { refs[d] = dev; names[dev.key] = dev.name }
        engine.update(dev.key, added ? 1 : -1)
    }

    func changed(_ key: String, connected: Bool, muted: Bool) {
        let name = names[key] ?? key
        var line = "\(name) \(connected ? "conectou" : "desconectou")"
        defer { note(line) }
        if connected, key.hasPrefix(logitech) { refreshHosts(key) }
        // A desconexão que nós mesmos provocamos não dispara mais nada (evita loop entre irmãos).
        if !connected, let t = sentAway.removeValue(forKey: key), Date().timeIntervalSince(t) < sentAwayWindow {
            line += " (enviado pelo troca)"; return
        }
        let relevant = config.devices[key] != nil || siblingKeys.contains(key)
        if muted { if relevant { line += " (ignorado: inicialização/sono)" }; return }
        guard config.enabled else { return }
        if !connected, siblingKeys.contains(key) { line += moveSiblings(leaving: key) }
        guard config.devices[key] != nil, let action = connected ? config.onConnect : config.onDisconnect else { return }
        if let last = lastFire[connected], Date().timeIntervalSince(last) < cooldown {
            line += " (cooldown)"; return
        }
        lastFire[connected] = Date()
        line += " → \(action.title)"
        perform(action)
    }

    /// Um irmão saiu deste Mac: manda os outros irmãos conectados para o canal configurado.
    func moveSiblings(leaving key: String) -> String {
        guard let target = config.siblingTarget ?? autoTarget else { return " (irmãos: escolha o destino no menu)" }
        let present = Set(refs.values.map(\.key))
        let others = siblingKeys.filter { $0 != key && present.contains($0) }
        for k in others {
            sentAway[k] = Date()
            let name = names[k] ?? k
            DispatchQueue.global(qos: .userInitiated).async {
                let ch = HIDPP.send(k, toHostNamed: target)
                DispatchQueue.main.async {
                    if ch == nil { self.sentAway[k] = nil }
                    self.note(ch.map { "\(name) → canal \($0 + 1) (\(target))" } ?? "\(name): falha ao mandar para \(target)")
                }
            }
        }
        return others.isEmpty ? "" : " → irmãos para \(target)"
    }

    /// Modo automático: todo Logitech que respondeu com seus canais Easy-Switch é irmão.
    var siblingKeys: Set<String> {
        config.autoSiblings ? Set(hosts.keys) : Set(config.siblings.keys)
    }

    /// Canal deste Mac em cada irmão, pelo nome.
    var hereNames: Set<String> {
        Set(hosts.values.compactMap { $0.names.indices.contains($0.current) ? $0.names[$0.current] : nil })
    }

    /// Sem destino escolhido: o único canal com nome comum a todos os irmãos, fora o deste Mac.
    var autoTarget: String? {
        let lists = siblingKeys.compactMap { hosts[$0]?.names }
        guard let first = lists.first else { return nil }
        let common = lists.reduce(Set(first)) { $0.intersection($1) }.subtracting(hereNames).subtracting([""])
        return common.count == 1 ? common.first : nil
    }

    func freezeSiblings() {
        guard config.autoSiblings else { return }
        config.siblings = Dictionary(uniqueKeysWithValues: siblingKeys.map { ($0, names[$0] ?? $0) })
        config.autoSiblings = false
    }

    func refreshHosts(_ key: String) {
        DispatchQueue.global(qos: .utility).async {
            let h = HIDPP.hosts(key)
            DispatchQueue.main.async {
                if let h { self.hosts[key] = h }  // falha não apaga o que já se sabia
                let name = self.names[key] ?? key
                self.note(h.map { "\(name): canal \($0.current + 1) de \($0.names.filter { !$0.isEmpty }.joined(separator: " | "))" }
                          ?? "\(name): sem HID++")
            }
        }
    }

    func perform(_ action: Action) {
        switch action {
        case .input(let input):
            let lg = config.lgCodes
            DispatchQueue.global(qos: .userInitiated).async {
                guard !DDC.setInput(input, lg: lg) else { return }
                DispatchQueue.main.async { self.note("DDC falhou ao trocar para \(input.title)") }
            }
        case .shortcut(let name):
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            p.arguments = ["run", name]
            p.terminationHandler = { p in
                guard p.terminationStatus != 0 else { return }
                DispatchQueue.main.async { self.note("\(name) falhou (código \(p.terminationStatus))") }
            }
            do { try p.run() } catch { note("\(name) falhou: \(error.localizedDescription)") }
        }
    }

    func note(_ s: String) {
        let t = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        log.insert("\(t)  \(s)", at: 0)
        log = Array(log.prefix(200))
        NSLog("troca: %@", s)
        // ponytail: arquivo cresce sem rotação; rotacionar se passar de alguns MB.
        if !FileManager.default.fileExists(atPath: logFile.path) {
            FileManager.default.createFile(atPath: logFile.path, contents: nil)
        }
        if let h = try? FileHandle(forWritingTo: logFile) {
            h.seekToEndOfFile()
            h.write(Data("\(Date().ISO8601Format())  \(s)\n".utf8))
            try? h.close()
        }
    }

    static func shortcutNames() -> [String] {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        p.arguments = ["list"]
        p.standardOutput = out
        guard (try? p.run()) != nil else { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init).sorted()
    }

    // MARK: dados para o menu e o painel

    struct KnownDevice: Identifiable { let id: String; let name: String; let connected: Bool }

    /// Conectados agora + os que estão na configuração (mesmo desconectados), por nome.
    var knownDevices: [KnownDevice] {
        let connected = Set(refs.values.map(\.key))
        var all = config.devices.merging(config.siblings) { a, _ in a }
        for d in refs.values { all[d.key] = d.name }
        for key in hosts.keys where all[key] == nil { all[key] = names[key] ?? key }
        return all.map { KnownDevice(id: $0.key, name: $0.value, connected: connected.contains($0.key)) }
            .sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    /// Destinos possíveis dos irmãos: canais com nome, menos o canal deste Mac.
    var siblingTargets: [String] {
        var t = Set(hosts.values.flatMap(\.names)).subtracting(hereNames).subtracting([""])
        if let c = config.siblingTarget { t.insert(c) }
        return t.sorted()
    }

    func setSibling(_ key: String, _ on: Bool) {
        freezeSiblings()  // escolher à mão desliga o automático, partindo do que ele tinha escolhido
        config.siblings[key] = on ? (names[key] ?? config.siblings[key] ?? key) : nil
    }

    func setAutoSiblings(_ on: Bool) {
        if on { config.autoSiblings = true } else { freezeSiblings() }
    }

    func openPermissionSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
    }

    var settingsWindow: NSWindow?

    @objc func openSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(app: self)))
            w.title = "Configurações do troca"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    // O menu fica só com o uso do dia a dia; a configuração mora no painel.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(ActionItem("Ativo", checked: config.enabled) { [unowned self] in config.enabled.toggle() })
        if !inputMonitoring {
            menu.addItem(ActionItem("⚠︎ Permitir Monitoramento de Entrada…") { [unowned self] in openPermissionSettings() })
        }
        menu.addItem(.separator())

        let now = NSMenuItem(title: "Trocar monitor para", action: nil, keyEquivalent: "")
        now.submenu = NSMenu()
        for i in Input.allCases { now.submenu!.addItem(ActionItem(i.title) { [unowned self] in perform(.input(i)) }) }
        menu.addItem(now)

        let logItem = NSMenuItem(title: "Eventos recentes", action: nil, keyEquivalent: "")
        logItem.submenu = NSMenu()
        for l in log.prefix(15).isEmpty ? ["(nenhum)"] : Array(log.prefix(15)) {
            logItem.submenu!.addItem(withTitle: l, action: nil, keyEquivalent: "")
        }
        menu.addItem(logItem)
        menu.addItem(.separator())

        let settings = NSMenuItem(title: "Configurações…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(NSMenuItem(title: "Sair", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }
}
