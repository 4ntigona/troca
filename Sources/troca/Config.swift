import AppKit

enum Action: Codable, Equatable {
    case input(Input)
    case shortcut(String)

    var title: String {
        switch self {
        case .input(let i): i.title
        case .shortcut(let n): "atalho “\(n)”"
        }
    }
}

struct Config: Codable, Equatable {
    var enabled = true
    var devices: [String: String] = [:]   // key → nome dos dispositivos vigiados
    var onConnect: Action?
    var onDisconnect: Action?
    var lgCodes = false

    static let key = "config"

    static func load(_ ud: UserDefaults = .standard) -> Config {
        if let data = ud.data(forKey: key), let c = try? JSONDecoder().decode(Config.self, from: data) { return c }
        var c = migrated(ud)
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
