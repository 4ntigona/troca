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

    // HID++: pedido long e leitura de resposta/erro (formato do teste 2).
    let req = HIDPP.request(10, 1, [1])
    precondition(req.count == 20 && Array(req.prefix(5)) == [0x11, 0xFF, 10, 0x1A, 1], "hidpp req: \(req)")
    precondition(HIDPP.parse([0x11, 0xFF, 10, 0x0A, 3, 0], feat: 10, fn: 0) == .ok([3, 0]))
    precondition(HIDPP.parse([0xFF, 10, 0x0A, 3, 0], feat: 10, fn: 0) == .ok([3, 0]))
    precondition(HIDPP.parse([0x11, 0xFF, 0xFF, 10, 0x0A, 2], feat: 10, fn: 0) == .error(2))
    precondition(HIDPP.parse([0x11, 0xFF, 8, 0x0A, 3, 0], feat: 10, fn: 0) == .other)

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
    c.siblings = ["1133:45105:Y": "LIFT"]; c.siblingTarget = "MacBook Pro de Pedro"
    c.save(ud)
    precondition(Config.load(ud) == c, "roundtrip")
    ud.set(Data(#"{"enabled":true,"devices":{},"lgCodes":true}"#.utf8), forKey: Config.key)  // config v0.1.0
    precondition(Config.load(ud).siblings.isEmpty && Config.load(ud).lgCodes, "config v0.1.0")
    precondition(!Config.load(ud).autoSiblings, "config existente não vira automático")
    ud.removePersistentDomain(forName: "troca.selftest")
    precondition(Config.load(ud).autoSiblings, "instalação nova = modo companheiro")
    ud.set("Monitor Macbook", forKey: "onDisconnect")
    precondition(!Config.load(ud).autoSiblings, "migração da v0.0.1 não vira automático")
    ud.removePersistentDomain(forName: "troca.selftest")
    let full = Hosts(current: 1, names: ["Mac mini", "MacBook Pro", "PC"])
    precondition(Hosts(current: 1, names: ["", "MacBook Pro", "PC"]).filling(from: full) == full, "nome vazio herda o anterior")
    precondition(Hosts(current: 0, names: ["A", "", ""]).filling(from: nil).names == ["A", "", ""], "sem leitura anterior")
    print("selftest ok")
}
