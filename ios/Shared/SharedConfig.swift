import Foundation

/// Endereço do PC e código de pareamento.
/// Prioridade: valores salvos no app (App Group) -> valores gravados na compilação.
/// Se o App Group não estiver disponível na assinatura usada, vale o BuildConfig.
enum SharedConfig {
    static let groupID = "group.com.example.iphonestream"

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: groupID) ?? .standard
    }

    static func load() -> (host: String, code: String) {
        let d = defaults
        let host = d.string(forKey: "host").flatMap { $0.isEmpty ? nil : $0 } ?? BuildConfig.host
        let code = d.string(forKey: "code").flatMap { $0.isEmpty ? nil : $0 } ?? BuildConfig.code
        return (host.trimmingCharacters(in: .whitespaces), code.trimmingCharacters(in: .whitespaces))
    }

    static func save(host: String, code: String) {
        defaults.set(host, forKey: "host")
        defaults.set(code, forKey: "code")
    }

    /// Aceita "192.168.1.50" ou "192.168.1.50:3000".
    static func hostWithPort(_ host: String) -> String {
        host.contains(":") ? host : host + ":3000"
    }
}
