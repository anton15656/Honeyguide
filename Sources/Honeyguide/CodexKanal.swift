import Foundation

@MainActor
final class CodexKanal: AnswerChannel {
    typealias Ereignis = ClaudeVerbindung.Ereignis
    nonisolated(unsafe) static var prozessStarts = 0

    private(set) var zustand = L("starting …")
    var antwortetGerade: Bool { empfaenger != nil }
    private(set) var runde = 0

    private let anleitung: String
    var denkstufe: String?
    private let modellWahl: String?
    private var prozess: Process?
    private var eingang: FileHandle?
    private let schreibReihe = DispatchQueue(label: "honeyguide.codex.schreiben")
    private var generation = 0
    private var naechsteID = 0
    private var bereit = false
    private var thread: String?
    private var turn: String?
    private var wartendeAntworten: [Int: ([String: Any]) -> Void] = [:]
    private var vorBereit: [() -> Void] = []
    private var empfaenger: ((Ereignis) -> Void)?
    private var ergebnis = ClaudeVerbindung.Ergebnis()
    private var angefangen = false
    private var unterbrochen = false
    private var modell: String?
    private var fuenfStunden: Double?
    private var woche: Double?
    private var frist: Task<Void, Never>?
    private let antwortFrist: Duration = .seconds(90)

    static let ohneWerkzeuge = ["apps", "browser_use", "browser_use_external", "computer_use", "code_mode_host", "image_generation",
                                "memories", "multi_agent", "plugins", "shell_tool", "unified_exec", "view_image", "hooks", "goals",
                                "sleep_tool", "tool_suggest", "in_app_browser", "skill_mcp_dependency_install", "web_search_request"]

    init(anleitung: String, modell: String?, denkstufe: String?) {
        self.anleitung = anleitung
        self.modellWahl = modell
        self.denkstufe = denkstufe
    }

    static func threadParameter(anleitung: String, modell: String?, ordner: String) -> [String: Any] {
        var p: [String: Any] = ["baseInstructions": anleitung, "sandbox": "read-only", "approvalPolicy": "never", "ephemeral": true, "cwd": ordner]
        if let modell, !modell.isEmpty { p["model"] = modell }
        return p
    }

    nonisolated static func findeCodex() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for pfad in ["\(home)/.local/bin/codex", "/opt/homebrew/bin/codex", "/usr/local/bin/codex", "\(home)/.npm-global/bin/codex"]
        where FileManager.default.isExecutableFile(atPath: pfad) {
            return URL(fileURLWithPath: pfad)
        }
        return nil
    }

    func starten() {
        if prozess == nil { prozessStarten() }
    }

    @discardableResult
    func fragen(_ inhalt: [[String: Any]], empfaenger neu: @escaping (Ereignis) -> Void) -> String {
        if prozess == nil { prozessStarten() }
        guard prozess != nil else {
            neu(.fehler(L("ChatGPT can't be reached: %@", zustand)))
            return "fehler"
        }
        if antwortetGerade { unterbrechen() }
        let eingabe: [[String: Any]] = inhalt.compactMap { teil in
            if teil["type"] as? String == "text" { return ["type": "text", "text": teil["text"] as? String ?? ""] }
            if let quelle = teil["source"] as? [String: Any], let daten = quelle["data"] as? String {
                return ["type": "image", "url": "data:\(quelle["media_type"] as? String ?? "image/jpeg");base64,\(daten)", "detail": "original"]
            }
            return nil
        }
        empfaenger = neu
        ergebnis = ClaudeVerbindung.Ergebnis()
        angefangen = false
        unterbrochen = false
        let senden = { [weak self] in
            guard let self, let thread = self.thread else { return }
            var parameter: [String: Any] = ["threadId": thread, "input": eingabe]
            if let stufe = self.denkstufe { parameter["effort"] = stufe }
            self.anfrage("turn/start", parameter) { [weak self] antwort in
                guard let self else { return }
                if let fehler = antwort["error"] as? [String: Any] { self.fehlschlag(Self.satz(fehler["message"] as? String)); return }
                self.turn = ((antwort["result"] as? [String: Any])?["turn"] as? [String: Any])?["id"] as? String
            }
            self.fristSetzen()
        }
        if bereit, thread != nil { senden() } else { vorBereit.append(senden) }
        return thread == nil ? "neu gestartet" : "vorgewärmt"
    }

    func unterbrechen() {
        guard let thread, let turn, empfaenger != nil else { return }
        unterbrochen = true
        anfrage("turn/interrupt", ["threadId": thread, "turnId": turn]) { _ in }
    }

    func neueRunde() {
        abschliessen(.fehler(L("The round has ended.")))
        thread = nil
        if bereit { threadStarten() }
    }

    func beenden() {
        abschliessen(.fehler(L("The round has ended.")))
        generation += 1
        frist?.cancel()
        try? eingang?.close()
        prozess?.terminate()
        prozess = nil
        eingang = nil
        bereit = false
        thread = nil
        vorBereit.removeAll()
        wartendeAntworten.removeAll()
    }

    private func prozessStarten() {
        guard let programm = Self.findeCodex() else {
            zustand = L("Program “codex” not found")
            return
        }
        generation += 1
        Self.prozessStarts += 1
        let meine = generation
        let p = Process()
        p.executableURL = programm
        p.arguments = ["app-server"] + Self.ohneWerkzeuge.flatMap { ["-c", "features.\($0)=false"] }
            + ["-c", "mcp_servers={}", "-c", "web_search=\"disabled\"",
               "-c", "notify=[]", "-c", "history.persistence=\"none\""]
        p.currentDirectoryURL = AppOrdner.claudeArbeitsordner
        var umgebung = ProcessInfo.processInfo.environment
        umgebung["PATH"] = programm.deletingLastPathComponent().path + ":/opt/homebrew/bin:/usr/local/bin:" + (umgebung["PATH"] ?? "/usr/bin:/bin")
        umgebung["OPENAI_API_KEY"] = nil
        p.environment = umgebung
        let rein = Pipe(), raus = Pipe(), fehler = Pipe()
        p.standardInput = rein
        p.standardOutput = raus
        p.standardError = fehler
        p.terminationHandler = { [weak self] beendet in
            let status = beendet.terminationStatus
            Task { @MainActor in self?.prozessEndete(generation: meine, status: status) }
        }
        do { try p.run() } catch {
            zustand = L("codex doesn't start: %@", error.localizedDescription)
            return
        }
        prozess = p
        eingang = rein.fileHandleForWriting
        zustand = L("starting …")
        let puffer = Zeilenpuffer()
        raus.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let daten = handle.availableData
            if daten.isEmpty { handle.readabilityHandler = nil }
            let zeilen = puffer.anhaengen(daten, ende: daten.isEmpty)
            guard !zeilen.isEmpty else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { for zeile in zeilen { self?.zeileVerarbeiten(zeile, generation: meine) } }
            }
        }
        fehler.fileHandleForReading.readabilityHandler = { handle in
            let daten = handle.availableData
            if !daten.isEmpty { Fehlerausgabe.anhaengen(daten) }
        }
        anfrage("initialize", ["clientInfo": ["name": "honeyguide", "title": "Honeyguide", "version": "0.1"]]) { [weak self] antwort in
            guard let self else { return }
            if let f = antwort["error"] as? [String: Any] { self.zustand = "codex: \(f["message"] as? String ?? L("error at start"))"; return }
            self.melden(["jsonrpc": "2.0", "method": "initialized", "params": [:] as [String: Any]])
            self.bereit = true
            self.threadStarten()
        }
    }

    private func threadStarten() {
        anfrage("thread/start", Self.threadParameter(anleitung: anleitung, modell: modellWahl, ordner: AppOrdner.claudeArbeitsordner.path)) { [weak self] antwort in
            guard let self else { return }
            if let f = antwort["error"] as? [String: Any] {
                self.zustand = "codex: \(f["message"] as? String ?? L("no conversation"))"
                let wartend = self.vorBereit
                self.vorBereit.removeAll()
                if !wartend.isEmpty { self.fehlschlag(Self.satz(f["message"] as? String)) }
                return
            }
            let r = antwort["result"] as? [String: Any]
            self.thread = (r?["thread"] as? [String: Any])?["id"] as? String
            self.modell = r?["model"] as? String
            self.runde += 1
            self.zustand = L("ready (ChatGPT%@, effort %@)", self.modell.map { ", \($0)" } ?? "", self.denkstufe ?? "auto")
            let wartend = self.vorBereit
            self.vorBereit.removeAll()
            for w in wartend { w() }
        }
    }

    private func prozessEndete(generation meine: Int, status: Int32) {
        guard meine == generation else { return }
        prozess = nil
        eingang = nil
        bereit = false
        thread = nil
        zustand = L("ended (code %@)", String(status))
        abschliessen(.fehler(L("ChatGPT (codex) ended unexpectedly (code %@). Please ask again.", String(status))))
    }

    private func anfrage(_ methode: String, _ parameter: [String: Any], antwort: @escaping ([String: Any]) -> Void) {
        naechsteID += 1
        wartendeAntworten[naechsteID] = antwort
        melden(["jsonrpc": "2.0", "id": naechsteID, "method": methode, "params": parameter])
    }

    private func melden(_ nachricht: [String: Any]) {
        guard let eingang, var daten = try? JSONSerialization.data(withJSONObject: nachricht) else { return }
        daten.append(0x0A)
        schreibReihe.async { try? eingang.write(contentsOf: daten) }
    }

    private func zeileVerarbeiten(_ zeile: String, generation meine: Int) {
        guard meine == generation, let daten = zeile.data(using: .utf8),
              let m = try? JSONSerialization.jsonObject(with: daten) as? [String: Any] else { return }
        if let id = m["id"] as? Int, m["method"] == nil {
            wartendeAntworten.removeValue(forKey: id)?(m)
            return
        }
        guard let methode = m["method"] as? String else { return }
        let p = m["params"] as? [String: Any] ?? [:]
        if let id = m["id"] {
            melden(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Honeyguide erlaubt keine Werkzeuge."]])
            return
        }
        switch methode {
        case "item/agentMessage/delta":
            guard p["threadId"] as? String == thread, let stueck = p["delta"] as? String, !stueck.isEmpty else { return }
            frist?.cancel()
            if !angefangen { angefangen = true; empfaenger?(.angefangen) }
            ergebnis.text += stueck
            empfaenger?(.text(stueck))
        case "thread/tokenUsage/updated":
            guard p["threadId"] as? String == thread, let last = (p["tokenUsage"] as? [String: Any])?["last"] as? [String: Any] else { return }
            ergebnis.eingabeToken = last["inputTokens"] as? Int
            ergebnis.cacheGelesen = last["cachedInputTokens"] as? Int
            ergebnis.ausgabeToken = (last["outputTokens"] as? Int).map { $0 + (last["reasoningOutputTokens"] as? Int ?? 0) }
        case "account/rateLimits/updated":
            let grenzen = p["rateLimits"] as? [String: Any]
            fuenfStunden = ((grenzen?["primary"] as? [String: Any])?["usedPercent"] as? Double).map { $0 / 100 }
            woche = ((grenzen?["secondary"] as? [String: Any])?["usedPercent"] as? Double).map { $0 / 100 }
        case "error":
            guard p["threadId"] as? String == thread, p["willRetry"] as? Bool != true else { return }
            fehlschlag(Self.satz((p["error"] as? [String: Any])?["message"] as? String))
        case "turn/completed":
            guard p["threadId"] as? String == thread else { return }
            let t = p["turn"] as? [String: Any]
            if let f = t?["error"] as? [String: Any], !unterbrochen, ergebnis.text.isEmpty {
                fehlschlag(Self.satz(f["message"] as? String))
                return
            }
            ergebnis.abgebrochen = unterbrochen
            ergebnis.modell = modell
            ergebnis.fuenfStunden = fuenfStunden
            ergebnis.woche = woche
            abschliessen(.fertig(ergebnis))
        default:
            break
        }
    }

    private func fristSetzen() {
        frist?.cancel()
        frist = Task { [weak self, antwortFrist] in
            try? await Task.sleep(for: antwortFrist)
            guard !Task.isCancelled, let self, self.empfaenger != nil, !self.angefangen else { return }
            self.fehlschlag(L("ChatGPT didn't answer for %ld seconds. Please ask again.", Int(antwortFrist.components.seconds)))
            self.neueRunde()
        }
    }

    private func fehlschlag(_ satz: String) { abschliessen(.fehler(satz)) }

    private func abschliessen(_ e: Ereignis) {
        frist?.cancel()
        turn = nil
        guard let ziel = empfaenger else { return }
        empfaenger = nil
        ziel(e)
    }

    nonisolated static func satz(_ meldung: String?) -> String {
        let m = meldung ?? L("unknown error")
        if m.localizedCaseInsensitiveContains("usage limit") { return L("Your ChatGPT quota is used up right now. (%@)", m) }
        if m.localizedCaseInsensitiveContains("login") || m.localizedCaseInsensitiveContains("auth") {
            return L("ChatGPT: please sign in once in Terminal with “codex login”. (%@)", m)
        }
        return "ChatGPT: \(m)"
    }
}
