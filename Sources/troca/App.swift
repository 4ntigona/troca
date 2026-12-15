// troca — troca a entrada do monitor (ou roda um atalho) quando um teclado/mouse conecta ou desconecta.
// Mesma ideia do gatilho "Devices" do Shortery: IOHIDManager observando todos os HID,
// debounce por dispositivo, silêncio na inicialização e no sono, cooldown por direção.
import AppKit
import IOKit.hid
import ServiceManagement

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

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    var config = Config.load() { didSet { config.save(); refreshIcon() } }
    var manager: IOHIDManager!
    var refs: [IOHIDDevice: Device] = [:]
    var names: [String: String] = [:]
    var lastFire: [Bool: Date] = [:]
    var log: [String] = []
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
        guard config.devices[key] != nil else { return }
        if muted { line += " (ignorado: inicialização/sono)"; return }
        guard config.enabled, let action = connected ? config.onConnect : config.onDisconnect else { return }
        if let last = lastFire[connected], Date().timeIntervalSince(last) < cooldown {
            line += " (cooldown)"; return
        }
        lastFire[connected] = Date()
        line += " → \(action.title)"
        perform(action)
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
        log = Array(log.prefix(30))
        NSLog("troca: %@", s)
    }

    func shortcutNames() -> [String] {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        p.arguments = ["list"]
        p.standardOutput = out
        guard (try? p.run()) != nil else { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init).sorted()
    }

    // O menu é refeito a cada abertura: lista de dispositivos e atalhos sempre atual.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(ActionItem("Ativo", checked: config.enabled) { [unowned self] in config.enabled.toggle() })
        menu.addItem(.separator())

        menu.addItem(.sectionHeader(title: "Dispositivos vigiados"))
        let connected = Set(refs.values.map(\.key))
        var all = config.devices
        for d in refs.values { all[d.key] = d.name }
        for (key, name) in all.sorted(by: { $0.value < $1.value }) {
            let title = connected.contains(key) ? name : "\(name) — desconectado"
            menu.addItem(ActionItem(title, checked: config.devices[key] != nil) { [unowned self] in
                config.devices[key] = config.devices[key] == nil ? name : nil
            })
        }
        menu.addItem(.separator())

        let shortcuts = shortcutNames()
        for (label, path) in [("Ao desconectar", \Config.onDisconnect), ("Ao conectar", \Config.onConnect)] {
            let current = config[keyPath: path]
            let set: (Action?) -> Void = { [unowned self] in config[keyPath: path] = $0 }
            let sub = NSMenu()
            sub.addItem(ActionItem("Nada", checked: current == nil) { set(nil) })
            sub.addItem(.sectionHeader(title: "Entrada do monitor"))
            for i in Input.allCases {
                sub.addItem(ActionItem(i.title, checked: current == .input(i)) { set(.input(i)) })
            }
            sub.addItem(.sectionHeader(title: "Atalho"))
            for s in shortcuts {
                sub.addItem(ActionItem(s, checked: current == .shortcut(s)) { set(.shortcut(s)) })
            }
            let item = NSMenuItem(title: "\(label): \(current?.title ?? "nada")", action: nil, keyEquivalent: "")
            item.submenu = sub
            menu.addItem(item)
        }

        let now = NSMenuItem(title: "Trocar agora para", action: nil, keyEquivalent: "")
        now.submenu = NSMenu()
        for i in Input.allCases { now.submenu!.addItem(ActionItem(i.title) { [unowned self] in perform(.input(i)) }) }
        menu.addItem(now)
        menu.addItem(ActionItem("Usar códigos LG", checked: config.lgCodes) { [unowned self] in config.lgCodes.toggle() })
        menu.addItem(.separator())

        let logItem = NSMenuItem(title: "Eventos recentes", action: nil, keyEquivalent: "")
        logItem.submenu = NSMenu()
        for l in log.isEmpty ? ["(nenhum)"] : log { logItem.submenu!.addItem(withTitle: l, action: nil, keyEquivalent: "") }
        menu.addItem(logItem)

        let login = SMAppService.mainApp
        menu.addItem(ActionItem("Iniciar com o macOS", checked: login.status == .enabled) { [unowned self] in
            do { try login.status == .enabled ? login.unregister() : login.register() }
            catch { note("login item: \(error.localizedDescription)") }
        })
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Sair", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }
}
