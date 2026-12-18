// HID++ 2.0 da Logitech pela interface 0xFF43/0x0202 (Bluetooth LE direto, índice 0xFF).
// Usado para mandar um periférico para outro canal Easy-Switch (features 0x1814 e 0x1815).
import Foundation
import IOKit.hid

struct Hosts: Equatable {
    var current: Int          // canal atual, começa em 0
    var names: [String]       // nome de cada canal; "" se o dispositivo não informar

    /// Às vezes o dispositivo informa um canal pareado sem nome (visto no MBP em 2026-12-18).
    /// O nome que já se conhecia para esse canal continua valendo.
    func filling(from old: Hosts?) -> Hosts {
        guard let old, old.names.count == names.count else { return self }
        var h = self
        for i in names.indices where names[i].isEmpty { h.names[i] = old.names[i] }
        return h
    }
}

final class HIDPP {
    static let softwareID: UInt8 = 0x0A

    static func request(_ feat: UInt8, _ fn: UInt8, _ params: [UInt8]) -> [UInt8] {
        var r = [UInt8](repeating: 0, count: 20)
        r[0] = 0x11; r[1] = 0xFF; r[2] = feat; r[3] = fn << 4 | softwareID
        for (i, p) in params.prefix(16).enumerated() { r[4 + i] = p }
        return r
    }

    enum Reply: Equatable { case ok([UInt8]), error(UInt8), other }

    /// Alguns caminhos do IOKit entregam o relatório sem o byte de ID; os dois formatos são aceitos.
    static func parse(_ b: [UInt8], feat: UInt8, fn: UInt8) -> Reply {
        let o = b.first == 0x11 ? 1 : 0
        guard b.count >= o + 5 else { return .other }
        if b[o + 1] == 0xFF, b[o + 2] == feat { return .error(b[o + 4]) }
        if b[o + 1] == feat, b[o + 2] == fn << 4 | softwareID { return .ok(Array(b[(o + 3)...])) }
        return .other
    }

    let device: IOHIDDevice
    private var replies: [[UInt8]] = []
    private let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)

    private init(_ d: IOHIDDevice) {
        device = d
        IOHIDDeviceRegisterInputReportCallback(d, buf, 64, { ctx, _, _, _, _, rep, len in
            Unmanaged<HIDPP>.fromOpaque(ctx!).takeUnretainedValue()
                .replies.append(Array(UnsafeBufferPointer(start: rep, count: len)))
        }, Unmanaged.passUnretained(self).toOpaque())
    }

    private func call(_ feat: UInt8, _ fn: UInt8, _ params: [UInt8] = [], wait: Bool = true) -> [UInt8]? {
        let r = HIDPP.request(feat, fn, params)
        replies.removeAll()
        guard IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0x11, r, r.count) == kIOReturnSuccess else { return nil }
        guard wait else { return [] }
        let end = Date() + 1
        while Date() < end {
            CFRunLoopRunInMode(.defaultMode, 0.02, true)
            while !replies.isEmpty {
                switch HIDPP.parse(replies.removeFirst(), feat: feat, fn: fn) {
                case .ok(let p): return p
                case .error: return nil
                case .other: continue
                }
            }
        }
        return nil
    }

    private func feature(_ id: UInt16) -> UInt8? {
        guard let p = call(0, 0, [UInt8(id >> 8), UInt8(id & 0xFF)]), p[0] != 0 else { return nil }
        return p[0]
    }

    private func hosts() -> (changeHost: UInt8, Hosts)? {
        guard let ch = feature(0x1814), let info = call(ch, 0) else { return nil }
        var h = Hosts(current: Int(info[1]), names: Array(repeating: "", count: Int(info[0])))
        if let hi = feature(0x1815) {
            // Um nome que falha no meio invalida a leitura inteira: uma lista sem o nome de um canal
            // tira esse canal do destino automático e faz o envio falhar (visto no MBP em 2026-12-18).
            for i in h.names.indices {
                guard let hinfo = call(hi, 1, [UInt8(i)]) else { return nil }
                var name: [UInt8] = []
                while name.count < Int(hinfo[4]) {
                    guard let chunk = call(hi, 3, [UInt8(i), UInt8(name.count)]) else { return nil }
                    let part = chunk.dropFirst(2).prefix(Int(hinfo[4]) - name.count)
                    if part.isEmpty { return nil }
                    name += part
                }
                h.names[i] = String(decoding: name, as: UTF8.self)
            }
        }
        return (ch, h)
    }

    /// Abre a interface HID++ do dispositivo `key` só pelo tempo de `body`.
    /// Bloqueia (até ~1 s por pedido sem resposta): chamar fora da main thread.
    private static func with<T>(_ key: String, _ body: (HIDPP) -> T?) -> T? {
        let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(m, [kIOHIDDeviceUsagePageKey: 0xFF43, kIOHIDDeviceUsageKey: 0x0202] as CFDictionary)
        let rl = CFRunLoopGetCurrent(), mode = CFRunLoopMode.defaultMode.rawValue
        IOHIDManagerScheduleWithRunLoop(m, rl!, mode)
        defer {
            IOHIDManagerUnscheduleFromRunLoop(m, rl!, mode)
            IOHIDManagerClose(m, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        guard IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess,
              let d = (IOHIDManagerCopyDevices(m) as? Set<IOHIDDevice>)?.first(where: { hidDevice($0)?.key == key })
        else { return nil }
        let h = HIDPP(d)
        defer { IOHIDDeviceRegisterInputReportCallback(d, h.buf, 64, nil, nil); h.buf.deallocate() }
        return body(h)
    }

    /// Logo após conectar o dispositivo ainda não responde ao HID++: tenta de novo algumas vezes.
    private static func retry<T>(_ times: Int = 4, _ f: () -> T?) -> T? {
        for i in 0..<times {
            if let v = f() { return v }
            if i < times - 1 { Thread.sleep(forTimeInterval: 1.5) }
        }
        return nil
    }

    /// Só conta como lido se veio ao menos um nome de canal.
    static func hosts(_ key: String) -> Hosts? {
        retry { with(key) { $0.hosts()?.1 }.flatMap { $0.names.contains { !$0.isEmpty } ? $0 : nil } }
    }

    /// Manda o dispositivo para o canal chamado `name`. Devolve o canal (começa em 0) ou nil.
    static func send(_ key: String, toHostNamed name: String) -> Int? {
        retry(3) { with(key) { h in
            guard let (ch, hosts) = h.hosts(), let target = hosts.names.firstIndex(of: name),
                  target != hosts.current, h.call(ch, 1, [UInt8(target)], wait: false) != nil else { return nil }
            return target
        } }
    }
}
