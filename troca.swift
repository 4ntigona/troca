// troca — roda um atalho (app Atalhos) quando um teclado/mouse conecta ou desconecta.
// Mesma ideia do gatilho "Devices" do Shortery: IOHIDManager observando todos os HID,
// debounce por dispositivo, silêncio na inicialização e no sono, cooldown por direção.
import AppKit
import IOKit.hid
import ServiceManagement

let settleDelay: TimeInterval = 1.5    // espera o dispositivo estabilizar antes de decidir
let cooldown: TimeInterval = 5         // K860 + Lift trocando juntos = um disparo só
let startupMute: TimeInterval = 3      // ignora a enumeração inicial
let wakeMute: TimeInterval = 10        // ignora desconexões espúrias ao dormir/acordar

struct Device { let key: String; let name: String }

func hidDevice(_ d: IOHIDDevice) -> Device? {
    func prop(_ k: String) -> Any? { IOHIDDeviceGetProperty(d, k as CFString) }
    // Só periféricos externos; o teclado interno do MacBook e afins ficam de fora.
    guard let t = prop(kIOHIDTransportKey) as? String,
          ["USB", "Bluetooth", "Bluetooth Low Energy"].contains(t),
          let name = prop(kIOHIDProductKey) as? String else { return nil }
    let v = prop(kIOHIDVendorIDKey) as? Int ?? 0, p = prop(kIOHIDProductIDKey) as? Int ?? 0
    // LocationID muda a cada conexão; vendor:product:serial é estável.
    return Device(key: "\(v):\(p):\(prop(kIOHIDSerialNumberKey) as? String ?? name)", name: name)
}

/// Conta as interfaces HID de cada dispositivo (um K860 aparece várias vezes) e só
/// reporta mudança de conectado/desconectado depois de `settle` segundos estável.
final class Engine {
    var present: [String: Int] = [:]
    var reported: [String: Bool] = [:]
    var pending: [String: DispatchWorkItem] = [:]
    var muteAllUntil: Date
    var muteDisconnectUntil = Date.distantPast
    let settle: TimeInterval
    let onChange: (_ key: String, _ connected: Bool, _ muted: Bool) -> Void

    init(settle: TimeInterval, muteAllUntil: Date, onChange: @escaping (String, Bool, Bool) -> Void) {
        self.settle = settle; self.muteAllUntil = muteAllUntil; self.onChange = onChange
    }

    func update(_ key: String, _ delta: Int) {
        present[key] = max(0, present[key, default: 0] + delta)
        pending[key]?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.settled(key) }
        pending[key] = w
        DispatchQueue.main.asyncAfter(deadline: .now() + settle, execute: w)
    }

    func settled(_ key: String) {
        let now = present[key, default: 0] > 0
        guard now != reported[key, default: false] else { return }
        reported[key] = now
        let t = Date()
        onChange(key, now, t < muteAllUntil || (!now && t < muteDisconnectUntil))
    }
}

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
    let ud = UserDefaults.standard
    let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    var manager: IOHIDManager!
    var refs: [IOHIDDevice: Device] = [:]
    var names: [String: String] = [:]
    var lastFire: [Bool: Date] = [:]
    var log: [String] = []
    lazy var engine = Engine(settle: settleDelay, muteAllUntil: Date() + startupMute) { [unowned self] in
        self.changed($0, connected: $1, muted: $2)
    }

    // Configuração: [key: nome] dos dispositivos vigiados, atalhos e liga/desliga.
    var watched: [String: String] {
        get { ud.dictionary(forKey: "devices") as? [String: String] ?? [:] }
        set { ud.set(newValue, forKey: "devices") }
    }
    var enabled: Bool {
        get { ud.object(forKey: "enabled") as? Bool ?? true }
        set { ud.set(newValue, forKey: "enabled"); refreshIcon() }
    }
    func shortcut(_ connected: Bool) -> String? { ud.string(forKey: connected ? "onConnect" : "onDisconnect") }

    func applicationDidFinishLaunching(_ n: Notification) {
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
        status.button?.appearsDisabled = !enabled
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
        guard watched[key] != nil else { return }
        if muted { line += " (ignorado: inicialização/sono)"; return }
        guard enabled, let sc = shortcut(connected) else { return }
        if let last = lastFire[connected], Date().timeIntervalSince(last) < cooldown {
            line += " (cooldown)"; return
        }
        lastFire[connected] = Date()
        line += " → \(sc)"
        run(sc)
    }

    func run(_ name: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        p.arguments = ["run", name]
        p.terminationHandler = { p in
            guard p.terminationStatus != 0 else { return }
            DispatchQueue.main.async { self.note("\(name) falhou (código \(p.terminationStatus))") }
        }
        do { try p.run() } catch { note("\(name) falhou: \(error.localizedDescription)") }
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
        menu.addItem(ActionItem("Ativo", checked: enabled) { [unowned self] in enabled.toggle() })
        menu.addItem(.separator())

        menu.addItem(NSMenuItem.sectionHeader(title: "Dispositivos vigiados"))
        let connected = Set(refs.values.map(\.key))
        var all = watched
        for d in refs.values { all[d.key] = d.name }
        for (key, name) in all.sorted(by: { $0.value < $1.value }) {
            let title = connected.contains(key) ? name : "\(name) — desconectado"
            menu.addItem(ActionItem(title, checked: watched[key] != nil) { [unowned self] in
                watched[key] = watched[key] == nil ? name : nil
            })
        }
        menu.addItem(.separator())

        let shortcuts = shortcutNames()
        for (connected, label) in [(false, "Ao desconectar"), (true, "Ao conectar")] {
            let current = shortcut(connected)
            let item = NSMenuItem(title: "\(label): \(current ?? "nada")", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            let key = connected ? "onConnect" : "onDisconnect"
            sub.addItem(ActionItem("Nada", checked: current == nil) { [unowned self] in ud.removeObject(forKey: key) })
            sub.addItem(.separator())
            for s in shortcuts {
                sub.addItem(ActionItem(s, checked: s == current) { [unowned self] in ud.set(s, forKey: key) })
            }
            item.submenu = sub
            menu.addItem(item)
        }
        menu.addItem(.separator())

        let logItem = NSMenuItem(title: "Eventos recentes", action: nil, keyEquivalent: "")
        let logMenu = NSMenu()
        for l in log.isEmpty ? ["(nenhum)"] : log { logMenu.addItem(withTitle: l, action: nil, keyEquivalent: "") }
        logItem.submenu = logMenu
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

func selftest() {
    var events: [String] = []
    let e = Engine(settle: 0.05, muteAllUntil: .distantPast) { events.append("\($0) \($1) \($2)") }
    func pump() { RunLoop.main.run(until: Date() + 0.15) }
    e.update("k", 1); e.update("k", -1); pump()           // piscou: nada
    precondition(events.isEmpty, "flap: \(events)")
    e.update("k", 1); e.update("k", 1); pump()            // duas interfaces = uma conexão
    precondition(events == ["k true false"], "connect: \(events)")
    e.update("k", -1); pump()                             // ainda resta uma interface
    precondition(events.count == 1, "partial: \(events)")
    e.update("k", -1); pump()
    precondition(events.last == "k false false", "disconnect: \(events)")
    e.muteDisconnectUntil = .distantFuture                // dormindo: desconexão silenciosa,
    e.update("k", 1); pump(); e.update("k", -1); pump()   // conexão ainda dispara
    precondition(events.suffix(2) == ["k true false", "k false true"], "sleep: \(events)")
    let m = Engine(settle: 0.05, muteAllUntil: .distantFuture) { events.append("\($0) \($1) \($2)") }
    m.update("x", 1); pump()                              // enumeração inicial: silenciosa
    precondition(events.last == "x true true", "startup: \(events)")
    print("selftest ok")
}

if CommandLine.arguments.contains("--selftest") { selftest(); exit(0) }
let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
