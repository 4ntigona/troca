import AppKit

func selftest() {
    // Engine: debounce, várias interfaces por dispositivo, silêncio no sono/inicialização.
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

    // DDC: pacote LG → HDMI 1 validado no LG ULTRAFINE.
    let p = DDC.packet(addr: 0x50, [0x03, 0xF4, 0x00, 0x90])
    precondition(p == [0x84, 0x03, 0xF4, 0x00, 0x90, 0x6E ^ 0x50 ^ 0x84 ^ 0x03 ^ 0xF4 ^ 0x90], "packet: \(p)")
    precondition(Input.dp1.code(lg: true) == 0xD0 && Input.hdmi1.code(lg: true) == 0x90)

    // Config: migração das chaves da v0.0.1 e ida e volta em JSON.
    let ud = UserDefaults(suiteName: "troca.selftest")!
    ud.removePersistentDomain(forName: "troca.selftest")
    ud.set(["1133:45913:X": "ERGO K860"], forKey: "devices")
    ud.set("Monitor Macbook", forKey: "onDisconnect")
    ud.set(false, forKey: "enabled")
    var c = Config.migrated(ud)
    precondition(c.devices == ["1133:45913:X": "ERGO K860"] && !c.enabled, "migrate: \(c)")
    precondition(c.onDisconnect == .shortcut("Monitor Macbook") && c.onConnect == nil, "migrate: \(c)")
    c.onConnect = .input(.dp1)
    c.save(ud)
    precondition(Config.load(ud) == c, "roundtrip")
    ud.removePersistentDomain(forName: "troca.selftest")
    print("selftest ok")
}

if CommandLine.arguments.contains("--selftest") { selftest(); exit(0) }
let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
