import AppKit

enum Action: Codable, Hashable {
    case input(Input)
    case shortcut(String)

    var title: String {
        switch self {
        case .input(let i): i.title
        case .shortcut(let n): String(localized: "shortcut “\(n)”")
        }
    }
}

struct Config: Codable, Equatable {
    var enabled = true
    var devices: [String: String] = [:]   // key → nome dos dispositivos vigiados
    var onConnect: Action?
    var onDisconnect: Action?
    var lgCodes = false
    var siblings: [String: String] = [:]  // key → nome dos periféricos-irmãos (Logitech)
    var siblingTarget: String?            // nome do canal para onde mandar os irmãos
    var autoSiblings = false              // todo Logitech com Easy-Switch é irmão (padrão em instalação nova)

    init() {}

    // Campos novos ausentes em configs antigas ficam com o padrão.
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        devices = try c.decodeIfPresent([String: String].self, forKey: .devices) ?? [:]
        onConnect = try c.decodeIfPresent(Action.self, forKey: .onConnect)
        onDisconnect = try c.decodeIfPresent(Action.self, forKey: .onDisconnect)
        lgCodes = try c.decodeIfPresent(Bool.self, forKey: .lgCodes) ?? false
        siblings = try c.decodeIfPresent([String: String].self, forKey: .siblings) ?? [:]
        siblingTarget = try c.decodeIfPresent(String.self, forKey: .siblingTarget)
        autoSiblings = try c.decodeIfPresent(Bool.self, forKey: .autoSiblings) ?? false
    }

    static let key = "config"

    static func load(_ ud: UserDefaults = .standard) -> Config {
        if let data = ud.data(forKey: key), let c = try? JSONDecoder().decode(Config.self, from: data) { return c }
        var c = migrated(ud)
        // Instalação nova (nada da v0.0.1): modo companheiro, irmãos automáticos e destino automático.
        // Basta liberar a permissão; ações de monitor ficam para quem configurar.
        c.autoSiblings = c == Config()
        c.lgCodes = NSScreen.screens.contains { $0.localizedName.uppercased().hasPrefix("LG") }
        return c
    }

    /// Chaves soltas da v0.0.1.
    static func migrated(_ ud: UserDefaults) -> Config {
        var c = Config()
        c.enabled = ud.object(forKey: "enabled") as? Bool ?? true
        c.devices = ud.dictionary(forKey: "devices") as? [String: String] ?? [:]
        c.onConnect = ud.string(forKey: "onConnect").map(Action.shortcut)
        c.onDisconnect = ud.string(forKey: "onDisconnect").map(Action.shortcut)
        return c
    }

    func save(_ ud: UserDefaults = .standard) {
        ud.set(try? JSONEncoder().encode(self), forKey: Config.key)
    }
}
