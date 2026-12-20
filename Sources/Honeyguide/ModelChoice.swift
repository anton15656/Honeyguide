import Foundation

struct ModelChoice: Codable, Equatable, Hashable, Sendable {
    enum Provider: String, Codable, Sendable { case claude, chatgpt, local }
    enum LocalAPI: String, Codable, Sendable { case ollama, openai }

    var provider: Provider
    var model: String
    var name: String
    var server: String? = nil
    var api: LocalAPI? = nil
    var program: String? = nil

    static let standard = ModelChoice(provider: .claude, model: "opus", name: "Opus")

    var fullName: String {
        switch provider {
        case .claude: return "Claude \(name)"
        case .chatgpt: return model.isEmpty ? "ChatGPT" : name
        case .local: return program.map { L("%@ in %@", name, $0) } ?? name
        }
    }

    var recipient: String {
        switch provider {
        case .claude: return "Anthropic"
        case .chatgpt: return "OpenAI"
        case .local:
            if let s = server, let host = URL(string: s)?.host, !Self.isOnThisMac(host) { return host }
            return L("%@ on this Mac", program ?? L("the local model"))
        }
    }

    static func isOnThisMac(_ host: String) -> Bool { ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host.lowercased()) }

    private static let key = "modellwahl", recentKey = "modellwahl.zuletzt", effortKey = "denkstufe"

    static var current: ModelChoice {
        get {
            if let data = UserDefaults.standard.data(forKey: key), let c = try? JSONDecoder().decode(ModelChoice.self, from: data) { return c }
            return standard
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(data, forKey: key) }
            recent = Self.addingRecent(newValue, to: recent)
        }
    }

    static var recent: [ModelChoice] {
        get {
            guard let data = UserDefaults.standard.data(forKey: recentKey),
                  let list = try? JSONDecoder().decode([ModelChoice].self, from: data) else { return [] }
            return list
        }
        set { if let data = try? JSONEncoder().encode(Array(newValue.prefix(3))) { UserDefaults.standard.set(data, forKey: recentKey) } }
    }

    static func addingRecent(_ c: ModelChoice, to list: [ModelChoice]) -> [ModelChoice] {
        Array(([c] + list.filter { !$0.sameModel(as: c) }).prefix(3))
    }

    func sameModel(as other: ModelChoice) -> Bool {
        provider == other.provider && model == other.model && (server ?? "") == (other.server ?? "")
    }

    static let auto = "auto"

    static var effort: String {
        get {
            return UserDefaults.standard.string(forKey: effortKey) ?? auto
        }
        set {
            UserDefaults.standard.set(newValue, forKey: effortKey)
        }
    }

    static let levelOrder = ["none", "minimal", "low", "medium", "high", "xhigh", "max", "ultra", "persistent"]

    static func level(chosen: String, auto measured: String, supported: [String]?) -> String? {
        let want = chosen == auto ? measured : chosen
        guard let supported else { return want }
        guard !supported.isEmpty else { return nil }
        if supported.contains(want) { return want }
        func rank(_ s: String) -> Int { levelOrder.firstIndex(of: s) ?? levelOrder.count }
        let lower = supported.filter { rank($0) < rank(want) }
        return lower.max(by: { rank($0) < rank($1) }) ?? supported.min(by: { rank($0) < rank($1) })
    }
}
