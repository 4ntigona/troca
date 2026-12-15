// Troca de entrada por DDC/CI no Apple Silicon, pela mesma API privada que o Lunar usa.
import Foundation
import IOKit

@_silgen_name("IOAVServiceCreateWithService")
private func IOAVServiceCreateWithService(_ a: CFAllocator?, _ s: io_service_t) -> Unmanaged<CFTypeRef>?
@_silgen_name("IOAVServiceWriteI2C")
private func IOAVServiceWriteI2C(_ s: CFTypeRef, _ chip: UInt32, _ addr: UInt32, _ buf: UnsafeMutableRawPointer, _ n: UInt32) -> IOReturn

enum Input: String, Codable, CaseIterable {
    case dp1, dp2, hdmi1, hdmi2

    var title: String {
        switch self {
        case .dp1: "DisplayPort 1"
        case .dp2: "DisplayPort 2"
        case .hdmi1: "HDMI 1"
        case .hdmi2: "HDMI 2"
        }
    }

    /// MCCS padrão (VCP 0x60) ou códigos próprios da LG (VCP 0xF4).
    /// ponytail: na LG só DP1/HDMI1 foram testados (LG ULTRAFINE); DP2/HDMI2 seguem o padrão 0xD_/0x9_.
    func code(lg: Bool) -> UInt16 {
        switch self {
        case .dp1: lg ? 0xD0 : 0x0F
        case .dp2: lg ? 0xD1 : 0x10
        case .hdmi1: lg ? 0x90 : 0x11
        case .hdmi2: lg ? 0x91 : 0x12
        }
    }
}

enum DDC {
    /// Pacote DDC/CI: [0x80|len, corpo…, checksum], checksum = XOR de 0x6E, endereço e bytes.
    static func packet(addr: UInt8, _ body: [UInt8]) -> [UInt8] {
        let p = [0x80 | UInt8(body.count)] + body
        return p + [p.reduce(0x6E ^ addr, ^)]
    }

    /// ponytail: primeiro monitor externo; escolher por EDID quando houver mais de um.
    static func externalService() -> CFTypeRef? {
        var it: io_iterator_t = 0
        guard IORegistryEntryCreateIterator(IORegistryGetRootEntry(kIOMainPortDefault), kIOServicePlane,
                                            IOOptionBits(kIORegistryIterateRecursively), &it) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(it) }
        while case let e = IOIteratorNext(it), e != 0 {
            defer { IOObjectRelease(e) }
            var name = [CChar](repeating: 0, count: 128)
            IORegistryEntryGetName(e, &name)
            guard String(cString: name) == "DCPAVServiceProxy",
                  IORegistryEntryCreateCFProperty(e, "Location" as CFString, kCFAllocatorDefault, 0)?
                      .takeRetainedValue() as? String == "External" else { continue }
            if let s = IOAVServiceCreateWithService(kCFAllocatorDefault, e) { return s.takeRetainedValue() }
        }
        return nil
    }

    /// Bloqueia ~100 ms; chamar fora da main thread. DDC perde comandos, então envia duas vezes.
    static func setInput(_ input: Input, lg: Bool) -> Bool {
        guard let s = externalService() else { return false }
        let addr: UInt8 = lg ? 0x50 : 0x51, value = input.code(lg: lg)
        var p = packet(addr: addr, [0x03, lg ? 0xF4 : 0x60, UInt8(value >> 8), UInt8(value & 0xFF)])
        var ok = false
        for _ in 0..<2 {
            ok = IOAVServiceWriteI2C(s, 0x37, UInt32(addr), &p, UInt32(p.count)) == kIOReturnSuccess || ok
            usleep(50_000)
        }
        return ok
    }
}
