import Foundation

struct ModelEntry: Codable, Equatable, Identifiable, Sendable {
    var choice: ModelChoice
    var detail: String? = nil
    var more = false
    var vision: Bool? = true
    var levels: [String] = []
    var defaultLevel: String? = nil
    var contextLength: Int? = nil
    var isDefault = false

    var id: String { "\(choice.provider.rawValue)|\(choice.server ?? "")|\(choice.model)" }
    var selectable: Bool { vision != false }
}

struct LocalServer: Codable, Equatable, Identifiable, Sendable {
    var program: String
    var address: String
    var api: ModelChoice.LocalAPI
    var models: [ModelEntry]
    var id: String { address }
}

@MainActor
final class ModelCatalog: ObservableObject {
    static let shared = ModelCatalog()

    @Published private(set) var claude: [ModelEntry] = []
    @Published private(set) var chatgpt: [ModelEntry] = []
    @Published private(set) var local: [LocalServer] = []
    @Published private(set) var claudeProblem: String?
    @Published private(set) var chatgptProblem: String?
    @Published private(set) var loading = false

    private static let cacheKey = "modellkatalog"
    private struct Cache: Codable { var claude: [ModelEntry]; var chatgpt: [ModelEntry] }

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.cacheKey), let c = try? JSONDecoder().decode(Cache.self, from: data) {
            claude = c.claude
            chatgpt = c.chatgpt
        }
    }

    static var customAddresses: [String] {
        get { UserDefaults.standard.stringArray(forKey: "lokaleAdressen") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "lokaleAdressen") }
    }

    func refresh() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        let claudeProgram = ClaudeVerbindung.findeClaude(), codexProgram = CodexKanal.findeCodex()
        let addresses = Self.standardAddresses + Self.customAddresses.map { ($0, nil) }
        async let c = Self.fetchClaude(program: claudeProgram)
        async let g = Self.fetchCodex(program: codexProgram)
        async let l = Self.scanLocal(addresses: addresses)
        let (cl, ch, lo) = await (c, g, l)
        switch cl {
        case .success(let list): claude = list; claudeProblem = nil
        case .failure(let p): claudeProblem = p.text
        }
        switch ch {
        case .success(let list): chatgpt = list; chatgptProblem = nil
        case .failure(let p): chatgptProblem = p.text
        }
        local = lo
        if let data = try? JSONEncoder().encode(Cache(claude: claude, chatgpt: chatgpt)) { UserDefaults.standard.set(data, forKey: Self.cacheKey) }
    }

    func refreshLocal() async {
        let addresses = Self.standardAddresses + Self.customAddresses.map { ($0, nil) }
        local = await Self.scanLocal(addresses: addresses)
    }

    func set(claude: [ModelEntry]? = nil, chatgpt: [ModelEntry]? = nil, local: [LocalServer]? = nil) {
        if let claude { self.claude = claude }
        if let chatgpt { self.chatgpt = chatgpt }
        if let local { self.local = local }
    }

    func entry(for c: ModelChoice) -> ModelEntry? {
        switch c.provider {
        case .claude: return claude.first { $0.choice.model == c.model }
        case .chatgpt: return c.model.isEmpty ? chatgpt.first { $0.isDefault } : chatgpt.first { $0.choice.model == c.model }
        case .local: return local.flatMap(\.models).first { $0.choice.sameModel(as: c) }
        }
    }

    func levels(for c: ModelChoice) -> [String]? {
        if c.provider == .local { return [] }
        return entry(for: c)?.levels
    }

    struct Problem: Error, Sendable { let text: String }

    nonisolated static func fetchClaude(program: URL?) async -> Result<[ModelEntry], Problem> {
        guard let program else { return .failure(Problem(text: L("`claude` not found."))) }
        let args = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                    "--system-prompt", "-", "--safe-mode", "--tools", "", "--disallowedTools", "*", "--strict-mcp-config",
                    "--permission-prompts", "none", "--no-session-persistence"]
        var env = ProcessInfo.processInfo.environment
        env.removeValue(forKey: "ANTHROPIC_API_KEY")
        env.removeValue(forKey: "ANTHROPIC_AUTH_TOKEN")
        let start = #"{"type":"control_request","request_id":"honeyguide-models","request":{"subtype":"initialize"}}"#
        let line = await JSONLines.run(program: program, arguments: args, environment: env, first: [start], folder: AppOrdner.claudeArbeitsordner) { m, _ in
            m["type"] as? String == "control_response"
        }
        guard let answer = JSONLines.object(line) else { return .failure(Problem(text: L("`claude` didn't send its list of models."))) }
        let inner = (answer["response"] as? [String: Any]).flatMap { ($0["response"] as? [String: Any]) ?? $0 }
        let list = parseClaude(inner?["models"] as? [[String: Any]] ?? [])
        return list.isEmpty ? .failure(Problem(text: L("`claude` didn't send its list of models."))) : .success(list)
    }

    nonisolated static func parseClaude(_ models: [[String: Any]]) -> [ModelEntry] {
        models.compactMap { m in
            guard let value = m["value"] as? String, value != "default" else { return nil }
            let name = m["displayName"] as? String ?? value
            return ModelEntry(choice: ModelChoice(provider: .claude, model: value, name: name),
                              detail: m["resolvedModel"] as? String, more: m["overflow"] as? Bool ?? false, vision: true,
                              levels: m["supportedEffortLevels"] as? [String] ?? [])
        }
    }

    nonisolated static func fetchCodex(program: URL?) async -> Result<[ModelEntry], Problem> {
        guard let program else { return .failure(Problem(text: L("`codex` not found."))) }
        var env = ProcessInfo.processInfo.environment
        env["OPENAI_API_KEY"] = nil
        env["PATH"] = program.deletingLastPathComponent().path + ":/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        let start = #"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"clientInfo":{"name":"honeyguide","title":"Honeyguide","version":"0.1"}}}"#
        let line = await JSONLines.run(program: program, arguments: ["app-server"], environment: env, first: [start], folder: AppOrdner.claudeArbeitsordner) { m, send in
            if m["id"] as? Int == 0, m["method"] == nil {
                send(#"{"jsonrpc":"2.0","method":"initialized","params":{}}"#)
                send(#"{"jsonrpc":"2.0","id":1,"method":"model/list","params":{"includeHidden":true}}"#)
                return false
            }
            return m["id"] as? Int == 1 && m["method"] == nil
        }
        let answer = JSONLines.object(line)
        if let error = answer?["error"] as? [String: Any] { return .failure(Problem(text: CodexKanal.satz(error["message"] as? String))) }
        let list = parseCodex(((answer?["result"] as? [String: Any])?["data"] as? [[String: Any]]) ?? [])
        return list.isEmpty ? .failure(Problem(text: L("`codex` didn't send its list of models."))) : .success(list)
    }

    nonisolated static func parseCodex(_ models: [[String: Any]]) -> [ModelEntry] {
        var list: [ModelEntry] = models.compactMap { m in
            guard let id = m["id"] as? String ?? m["model"] as? String else { return nil }
            let levels = (m["supportedReasoningEfforts"] as? [[String: Any]] ?? []).compactMap { $0["reasoningEffort"] as? String }
            let modal = m["inputModalities"] as? [String]
            return ModelEntry(choice: ModelChoice(provider: .chatgpt, model: id, name: m["displayName"] as? String ?? id),
                              more: m["hidden"] as? Bool ?? false, vision: modal.map { $0.contains("image") } ?? true,
                              levels: levels, defaultLevel: m["defaultReasoningEffort"] as? String, isDefault: m["isDefault"] as? Bool ?? false)
        }
        if let standard = list.first(where: { $0.isDefault }) {
            var follow = standard
            follow.choice = ModelChoice(provider: .chatgpt, model: "", name: "ChatGPT")
            follow.detail = standard.choice.name
            list.insert(follow, at: 0)
            if let i = list.firstIndex(where: { $0.isDefault && !$0.choice.model.isEmpty }) { list[i].isDefault = false }
        }
        return list
    }

    nonisolated static let standardAddresses: [(String, String?)] = [
        ("http://127.0.0.1:11434", "Ollama"), ("http://127.0.0.1:1234", "LM Studio"), ("http://127.0.0.1:8080", nil),
        ("http://127.0.0.1:1337", "Jan"), ("http://127.0.0.1:8000", nil), ("http://127.0.0.1:12434/engines", "Docker Model Runner"),
        ("http://127.0.0.1:5001", "KoboldCpp"), ("http://127.0.0.1:4891", "GPT4All"),
    ]

    nonisolated static func scanLocal(addresses: [(String, String?)], timeout: TimeInterval = 1.5) async -> [LocalServer] {
        await withTaskGroup(of: (Int, LocalServer?).self) { group in
            for (i, (address, name)) in addresses.enumerated() {
                group.addTask { (i, await probeServer(address, guess: name, timeout: timeout)) }
            }
            var found: [(Int, LocalServer)] = []
            for await (i, s) in group { if let s { found.append((i, s)) } }
            return found.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    nonisolated static func probeServer(_ raw: String, guess: String?, timeout: TimeInterval) async -> LocalServer? {
        let address = raw.hasSuffix("/") ? String(raw.dropLast()) : raw
        let http = LocalHTTP(timeout: timeout)
        let host = URL(string: address).map { "\($0.host ?? ""):\($0.port.map(String.init) ?? "")" } ?? address
        if let tags = await http.json("\(address)/api/tags"), let models = tags["models"] as? [[String: Any]] {
            var entries: [ModelEntry] = []
            for m in models {
                guard let name = m["name"] as? String ?? m["model"] as? String else { continue }
                let show = await http.json("\(address)/api/show", body: ["model": name])
                let caps = show?["capabilities"] as? [String]
                if let caps, caps.contains("embedding"), !caps.contains("completion") { continue }
                let details = m["details"] as? [String: Any]
                let size = [details?["parameter_size"] as? String, details?["quantization_level"] as? String].compactMap { $0 }.joined(separator: " · ")
                let info = show?["model_info"] as? [String: Any] ?? [:]
                let context = info.first { $0.key.hasSuffix(".context_length") }?.value as? Int
                entries.append(ModelEntry(choice: ModelChoice(provider: .local, model: name, name: name, server: address, api: .ollama, program: "Ollama"),
                                          detail: size.isEmpty ? nil : size, vision: caps.map { $0.contains("vision") },
                                          levels: [], contextLength: context))
            }
            return LocalServer(program: "Ollama", address: address, api: .ollama, models: entries)
        }
        if let v1 = await http.json("\(address)/api/v1/models"), let models = v1["models"] as? [[String: Any]] {
            let entries: [ModelEntry] = models.compactMap { m in
                guard (m["type"] as? String ?? "llm") == "llm", let key = m["key"] as? String else { return nil }
                let caps = m["capabilities"] as? [String: Any]
                return ModelEntry(choice: ModelChoice(provider: .local, model: key, name: m["display_name"] as? String ?? key, server: address, api: .openai, program: "LM Studio"),
                                  detail: m["params_string"] as? String, vision: caps?["vision"] as? Bool ?? false, levels: [],
                                  contextLength: m["max_context_length"] as? Int)
            }
            return LocalServer(program: "LM Studio", address: address, api: .openai, models: entries)
        }
        if let v0 = await http.json("\(address)/api/v0/models"), let models = v0["data"] as? [[String: Any]] {
            let entries: [ModelEntry] = models.compactMap { m in
                guard let id = m["id"] as? String, let type = m["type"] as? String, type == "llm" || type == "vlm" else { return nil }
                return ModelEntry(choice: ModelChoice(provider: .local, model: id, name: id, server: address, api: .openai, program: "LM Studio"),
                                  vision: type == "vlm", levels: [], contextLength: m["max_context_length"] as? Int)
            }
            return LocalServer(program: "LM Studio", address: address, api: .openai, models: entries)
        }
        guard let list = await http.json("\(address)/v1/models"), let data = list["data"] as? [[String: Any]] else { return nil }
        let props = await http.json("\(address)/props")
        let modalities = props?["modalities"] as? [String: Any]
        let program = props != nil ? "llama.cpp" : (guess ?? L("Local server (%@)", host))
        let entries: [ModelEntry] = data.compactMap { m in
            guard let id = m["id"] as? String else { return nil }
            return ModelEntry(choice: ModelChoice(provider: .local, model: id, name: id, server: address, api: .openai, program: program),
                              vision: modalities?["vision"] as? Bool, levels: [])
        }
        return LocalServer(program: program, address: address, api: .openai, models: entries)
    }
}

struct LocalHTTP: Sendable {
    let timeout: TimeInterval

    func json(_ url: String, body: [String: Any]? = nil) async -> [String: Any]? {
        guard let u = URL(string: url) else { return nil }
        var r = URLRequest(url: u, timeoutInterval: timeout)
        if let body {
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        guard let (data, response) = try? await LocalChannel.session.data(for: r),
              let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

enum JSONLines {
    nonisolated static func object(_ line: Data?) -> [String: Any]? {
        line.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    nonisolated static func run(program: URL, arguments: [String], environment: [String: String], first: [String], timeout: TimeInterval = 20,
                                folder: URL = FileManager.default.temporaryDirectory,
                                until: @escaping @Sendable ([String: Any], (String) -> Void) -> Bool) async -> Data? {
        await withCheckedContinuation { (cont: CheckedContinuation<Data?, Never>) in
            let p = Process()
            p.executableURL = program
            p.arguments = arguments
            p.environment = environment
            p.currentDirectoryURL = folder
            let rein = Pipe(), raus = Pipe()
            p.standardInput = rein
            p.standardOutput = raus
            p.standardError = FileHandle.nullDevice
            let state = JSONLinesState(cont: cont, process: p, input: rein.fileHandleForWriting)
            let puffer = Zeilenpuffer()
            raus.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty { handle.readabilityHandler = nil; state.finish(nil); return }
                for line in puffer.anhaengen(data, ende: false) {
                    guard let d = line.data(using: .utf8), let m = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
                    if until(m, state.send) { state.finish(d); return }
                }
            }
            p.terminationHandler = { _ in state.finish(nil) }
            do { try p.run() } catch { state.finish(nil); return }
            for line in first { state.send(line) }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { state.finish(nil) }
        }
    }
}

private final class JSONLinesState: @unchecked Sendable {
    private let lock = NSLock()
    private var cont: CheckedContinuation<Data?, Never>?
    private let process: Process
    private let input: FileHandle

    init(cont: CheckedContinuation<Data?, Never>, process: Process, input: FileHandle) {
        self.cont = cont
        self.process = process
        self.input = input
    }

    func send(_ line: String) {
        try? input.write(contentsOf: Data((line + "\n").utf8))
    }

    func finish(_ result: Data?) {
        lock.lock()
        let c = cont
        cont = nil
        lock.unlock()
        guard let c else { return }
        try? input.close()
        if process.isRunning { process.terminate() }
        c.resume(returning: result)
    }
}
