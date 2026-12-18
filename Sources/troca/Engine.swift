import Foundation
import IOKit.hid

let settleDelay: TimeInterval = 1.5    // espera o dispositivo estabilizar antes de decidir
let cooldown: TimeInterval = 5         // K860 + Lift trocando juntos = um disparo só
let startupMute: TimeInterval = 3      // ignora a enumeração inicial
let wakeMute: TimeInterval = 10        // ignora desconexões espúrias ao dormir/acordar
let sentAwayWindow: TimeInterval = 15  // desconexão de um irmão que o troca mandou embora
let idleDisconnect: TimeInterval = 30 * 60  // desconexão após 30 min sem uso = Bluetooth ocioso, não troca
let logitech = "1133:"                 // prefixo da key dos dispositivos Logitech (VendorID 0x046D)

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
