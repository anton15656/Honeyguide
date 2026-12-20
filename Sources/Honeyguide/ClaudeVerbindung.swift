import Foundation

@MainActor
final class ClaudeVerbindung {
    enum Ereignis {
        case angefangen
        case denkt(Int)
        case text(String)
        case fertig(Ergebnis)
        case fehler(String)
    }

    struct Ergebnis {
        var text = ""
        var abgebrochen = false
        var eingabeToken: Int?
        var cacheGelesen: Int?
        var cacheGeschrieben: Int?
        var cache5m: Int?
        var cache1h: Int?
        var ausgabeToken: Int?
        var kostenUSD: Double?
        var fuenfStunden: Double?
        var woche: Double?
        var modell: String?
    }

    static var wahl: ModelChoice { ModelChoice.current }
    static var nutztLokal: Bool { wahl.provider == .local }
    static var anbieter: String { wahl.recipient }
    nonisolated(unsafe) static var prozessStarts = 0

    private var claudeZustand = L("starting …")
    var zustand: String { Self.wahl.provider == .claude ? claudeZustand : (nebenHolen()?.zustand ?? L("starting …")) }
    var antwortetGerade: Bool { Self.wahl.provider == .claude ? !schlange.isEmpty : (neben?.antwortetGerade ?? false) }
    var rundenNummer: Int {
        if Self.wahl.provider == .claude { return prozess == nil ? -1 : generation }
        return neben.map { 100_000 * (nebenNummer + 1) + $0.runde } ?? -1
    }
    private var neben: AnswerChannel?
    private var nebenWahl: ModelChoice?
    private var nebenNummer = 0
    private func nebenHolen() -> AnswerChannel? {
        let w = Self.wahl
        guard w.provider != .claude else { return nil }
        if let neben, nebenWahl == w {
            neben.denkstufe = stufeJetzt
            return neben
        }
        neben?.beenden()
        neben = nil
        guard let text = anleitung() else { return nil }
        if w.provider == .chatgpt {
            neben = CodexKanal(anleitung: text, modell: w.model.isEmpty ? nil : w.model, denkstufe: stufeJetzt)
        } else {
            neben = LocalChannel(anleitung: text, wahl: w, contextLength: ModelCatalog.shared.entry(for: w)?.contextLength)
        }
        nebenWahl = w
        nebenNummer += 1
        return neben
    }
    private func anleitung() -> String? {
        if let eigenerSystemprompt { return eigenerSystemprompt }
        guard let datei = Bundle.main.url(forResource: "systemprompt", withExtension: "md")
            .flatMap({ try? String(contentsOf: $0, encoding: .utf8) }) else { return nil }
        return Zeichenweg.anleitung(basis: datei) ?? datei
    }

    private struct Wartend {
        let nummer: Int
        let empfaenger: (Ereignis) -> Void
        var unterbrochen = false
    }

    private var prozess: Process?
    private var naechsteNummer = 0
    private var letzteAntwortZeile = Date.distantPast
    private var eingang: FileHandle?
    private let schreibReihe = DispatchQueue(label: "honeyguide.claude.schreiben")
    private var generation = 0
    private var gestartetUm: Date?
    private var schlange: [Wartend] = []
    private var fragenInRunde = 0
    private var modell: String?
    private var fuenfStunden: Double?
    private var woche: Double?
    private var rundenKosten = 0.0
    private var rundenEnde: Task<Void, Never>?
    private var schnelleAbstuerze = 0

    private let eigenerSystemprompt: String?
    private let festesModell: String?
    private let ohneZwischenspeicher: Bool
    let denkstufe: String
    var stufeJetzt: String? {
        let w = festesModell.map { ModelChoice(provider: .claude, model: $0, name: $0) } ?? Self.wahl
        return ModelChoice.level(chosen: ModelChoice.effort, auto: denkstufe, supported: ModelCatalog.shared.levels(for: w))
    }

    init(systemprompt: String? = nil, modell: String? = nil, ohneZwischenspeicher: Bool = false, denkstufe: String = "low") {
        eigenerSystemprompt = systemprompt
        festesModell = modell
        self.ohneZwischenspeicher = ohneZwischenspeicher
        self.denkstufe = denkstufe
    }
    private var modellJetzt: String { festesModell ?? (Self.wahl.provider == .claude ? Self.wahl.model : ModelChoice.standard.model) }

    private let rundenPause: Duration = .seconds(10 * 60)
    private let antwortFrist: Duration = .seconds(20)

    func starten() {
        if Self.wahl.provider != .claude {
            if prozess != nil { claudeBeenden() }
            nebenHolen()?.starten()
            return
        }
        if prozess == nil { prozessStarten() }
    }

    @discardableResult
    func fragen(_ inhalt: [[String: Any]], empfaenger: @escaping (Ereignis) -> Void) -> String {
        rundenEnde?.cancel()
        if Self.wahl.provider != .claude {
            if prozess != nil { claudeBeenden() }
            guard let kanal = nebenHolen() else { empfaenger(.fehler(L("The instructions are missing from the app."))); return "fehler" }
            return kanal.fragen(inhalt) { [weak self] e in
                if case .fertig = e { self?.rundenEndePlanen() }
                empfaenger(e)
            }
        }
        var art = "vorgewärmt"
        if prozess == nil {
            prozessStarten()
            art = "neu gestartet"
        }
        guard let eingang else {
            empfaenger(.fehler(L("Claude can't be reached: %@", zustand)))
            return "fehler"
        }
        if antwortetGerade { unterbrechen() }

        let nachricht: [String: Any] = ["type": "user", "message": ["role": "user", "content": inhalt]]
        guard var daten = try? JSONSerialization.data(withJSONObject: nachricht) else {
            empfaenger(.fehler(L("The question couldn't be prepared.")))
            return "fehler"
        }
        daten.append(0x0A)
        fragenInRunde += 1
        naechsteNummer += 1
        schlange.append(Wartend(nummer: naechsteNummer, empfaenger: empfaenger))
        schreiben(daten, in: eingang)
        fristUeberwachen(naechsteNummer, gesendet: Date())
        return "\(art), Frage \(fragenInRunde) der Runde"
    }

    private func fristUeberwachen(_ nummer: Int, gesendet: Date) {
        Task { [weak self, antwortFrist] in
            try? await Task.sleep(for: antwortFrist)
            guard let self, self.schlange.contains(where: { $0.nummer == nummer }), self.letzteAntwortZeile < gesendet else { return }
            let sekunden = antwortFrist.components.seconds
            Fehlerausgabe.anhaengen(Data("Honeyguide: \(sekunden) s nach der Frage noch keine Antwort, claude wird neu gestartet\n".utf8))
            let offen = self.schlange
            self.schlange.removeAll()
            for wartend in offen {
                wartend.empfaenger(.fehler(L("Claude didn't answer for %ld seconds. I'm restarting it, please ask again.", Int(sekunden))))
            }
            self.neueRunde()
        }
    }

    func unterbrechen() {
        neben?.unterbrechen()
        guard let eingang, let index = schlange.firstIndex(where: { !$0.unterbrochen }) else { return }
        schlange[index].unterbrochen = true
        let anfrage: [String: Any] = ["type": "control_request", "request_id": "abbruch-\(UUID().uuidString)",
                                      "request": ["subtype": "interrupt"]]
        if var daten = try? JSONSerialization.data(withJSONObject: anfrage) {
            daten.append(0x0A)
            schreiben(daten, in: eingang)
        }
    }

    func neueRunde() {
        if Self.wahl.provider != .claude {
            rundenEnde?.cancel()
            claudeBeenden()
            if let neben, nebenWahl == Self.wahl { neben.denkstufe = stufeJetzt; neben.neueRunde() } else { _ = nebenHolen() }
            return
        }
        beenden()
        prozessStarten()
    }

    func beenden() {
        neben?.beenden()
        neben = nil
        nebenWahl = nil
        claudeBeenden()
    }

    private func claudeBeenden() {
        rundenEnde?.cancel()
        generation += 1
        let offen = schlange
        schlange.removeAll()
        for wartend in offen { wartend.empfaenger(.fehler(L("The round has ended."))) }
        try? eingang?.close()
        prozess?.terminate()
        prozess = nil
        eingang = nil
    }

    private func prozessStarten() {
        guard let programm = Self.findeClaude() else {
            claudeZustand = L("Program “claude” not found")
            return
        }
        let anweisungen = Bundle.main.url(forResource: "systemprompt", withExtension: "md")
        guard eigenerSystemprompt != nil || anweisungen != nil else {
            claudeZustand = L("System prompt missing from the app")
            return
        }
        let zeichenweg = eigenerSystemprompt == nil
            ? anweisungen.flatMap { try? String(contentsOf: $0, encoding: .utf8) }.flatMap { Zeichenweg.anleitung(basis: $0) } : nil
        let systemprompt = eigenerSystemprompt ?? zeichenweg
        generation += 1
        Self.prozessStarts += 1
        let meine = generation
        let stufe = stufeJetzt
        let p = Process()
        p.executableURL = programm
        p.arguments = [
            "-p",
            "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
            "--include-partial-messages",
            "--model", modellJetzt,
        ] + (stufe.map { ["--effort", $0] } ?? []) + (systemprompt.map { ["--system-prompt", $0] }
             ?? ["--system-prompt-file", anweisungen!.path]) + [
            "--safe-mode",
            "--tools", "", "--disallowedTools", "*",
            "--strict-mcp-config",
            "--permission-prompts", "none",
            "--no-session-persistence",
        ]
        p.currentDirectoryURL = AppOrdner.claudeArbeitsordner
        p.environment = Self.umgebung(ohneZwischenspeicher: ohneZwischenspeicher)
        let rein = Pipe(), raus = Pipe(), fehler = Pipe()
        p.standardInput = rein
        p.standardOutput = raus
        p.standardError = fehler
        p.terminationHandler = { [weak self] beendet in
            let status = beendet.terminationStatus
            Task { @MainActor in self?.prozessEndete(generation: meine, status: status) }
        }
        do {
            try p.run()
        } catch {
            claudeZustand = L("claude doesn't start: %@", error.localizedDescription)
            return
        }
        prozess = p
        eingang = rein.fileHandleForWriting
        gestartetUm = Date()
        fragenInRunde = 0
        rundenKosten = 0
        let name = ModelCatalog.shared.entry(for: ModelChoice(provider: .claude, model: modellJetzt, name: ""))?.choice.name ?? modellJetzt
        claudeZustand = L("ready (%@, effort %@)", name, stufe ?? "auto")

        let puffer = Zeilenpuffer()
        raus.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let daten = handle.availableData
            if daten.isEmpty { handle.readabilityHandler = nil }
            let zeilen = puffer.anhaengen(daten, ende: daten.isEmpty)
            guard !zeilen.isEmpty else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    for zeile in zeilen { self?.zeileVerarbeiten(zeile, generation: meine) }
                }
            }
        }
        fehler.fileHandleForReading.readabilityHandler = { handle in
            let daten = handle.availableData
            if !daten.isEmpty { Fehlerausgabe.anhaengen(daten) }
        }
    }

    private func schreiben(_ daten: Data, in handle: FileHandle) {
        schreibReihe.async { try? handle.write(contentsOf: daten) }
    }

    private func prozessEndete(generation meine: Int, status: Int32) {
        guard meine == generation else { return }
        let lebte = gestartetUm.map { Date().timeIntervalSince($0) } ?? 0
        prozess = nil
        eingang = nil
        let offen = schlange
        schlange.removeAll()
        for wartend in offen {
            wartend.empfaenger(.fehler(L("Claude ended unexpectedly (code %@). I'm restarting, please ask again.", String(status))))
        }
        schnelleAbstuerze = lebte < 10 ? schnelleAbstuerze + 1 : 0
        guard schnelleAbstuerze < 3 else {
            claudeZustand = L("keeps stopping – please check “claude” in Terminal")
            return
        }
        claudeZustand = L("restarting …")
        Task {
            try? await Task.sleep(for: .seconds(1))
            if self.prozess == nil { self.prozessStarten() }
        }
    }

    private func rundenEndePlanen() {
        rundenEnde?.cancel()
        rundenEnde = Task { [weak self, rundenPause] in
            try? await Task.sleep(for: rundenPause)
            guard !Task.isCancelled, let self, !self.antwortetGerade else { return }
            self.neueRunde()
        }
    }

    private func zeileVerarbeiten(_ zeile: String, generation meine: Int) {
        guard meine == generation, let daten = zeile.data(using: .utf8),
              let meldung = try? JSONSerialization.jsonObject(with: daten) as? [String: Any] else { return }
        let erster = schlange.first?.empfaenger
        let art = meldung["type"] as? String
        if art == "stream_event" || art == "result" { letzteAntwortZeile = Date() }
        switch art {
        case "system":
            switch meldung["subtype"] as? String {
            case "init":
                modell = meldung["model"] as? String
            case "thinking_tokens":
                if let anzahl = meldung["estimated_tokens"] as? Int { erster?(.denkt(anzahl)) }
            default:
                break
            }
        case "stream_event":
            guard let ereignis = meldung["event"] as? [String: Any] else { return }
            switch ereignis["type"] as? String {
            case "message_start":
                erster?(.angefangen)
            case "content_block_delta":
                if let delta = ereignis["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
                   let text = delta["text"] as? String {
                    erster?(.text(text))
                }
            default:
                break
            }
        case "rate_limit_event":
            if let info = meldung["rate_limit_info"] as? [String: Any],
               let fenster = info["unifiedWindows"] as? [String: Any] {
                fuenfStunden = (fenster["five_hour"] as? [String: Any])?["utilization"] as? Double ?? fuenfStunden
                woche = (fenster["seven_day"] as? [String: Any])?["utilization"] as? Double ?? woche
            }
        case "result":
            var kosten: Double?
            if let gesamt = meldung["total_cost_usd"] as? Double {
                kosten = max(0, gesamt - rundenKosten)
                rundenKosten = gesamt
            }
            guard !schlange.isEmpty else { return }
            let wartend = schlange.removeFirst()
            let abgebrochen = wartend.unterbrochen && meldung["subtype"] as? String == "error_during_execution"
            if meldung["is_error"] as? Bool == true && !abgebrochen {
                wartend.empfaenger(.fehler(Self.fehlerSatz(meldung)))
            } else {
                wartend.empfaenger(.fertig(ergebnis(aus: meldung, abgebrochen: abgebrochen, kosten: kosten)))
            }
            if schlange.isEmpty { rundenEndePlanen() }
        default:
            break
        }
    }

    private func ergebnis(aus meldung: [String: Any], abgebrochen: Bool, kosten: Double?) -> Ergebnis {
        var e = Ergebnis()
        e.text = meldung["result"] as? String ?? ""
        e.abgebrochen = abgebrochen
        if let verbrauch = meldung["usage"] as? [String: Any] {
            let teile = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"].compactMap { verbrauch[$0] as? Int }
            if !teile.isEmpty { e.eingabeToken = teile.reduce(0, +) }
            e.cacheGeschrieben = verbrauch["cache_creation_input_tokens"] as? Int
            e.cacheGelesen = verbrauch["cache_read_input_tokens"] as? Int
            let dauer = verbrauch["cache_creation"] as? [String: Any]
            e.cache5m = dauer?["ephemeral_5m_input_tokens"] as? Int
            e.cache1h = dauer?["ephemeral_1h_input_tokens"] as? Int
            e.ausgabeToken = verbrauch["output_tokens"] as? Int
        }
        e.kostenUSD = kosten
        e.fuenfStunden = fuenfStunden
        e.woche = woche
        e.modell = modell
        return e
    }

    private static func fehlerSatz(_ meldung: [String: Any]) -> String {
        let text = (meldung["result"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if meldung["api_error_status"] as? Int == 429 || text.localizedCaseInsensitiveContains("limit") {
            return text.isEmpty ? L("Your Claude quota is used up right now.")
                                : L("Your Claude quota is used up right now. Claude says: %@", text)
        }
        return text.isEmpty ? L("Claude reported an error.") : L("Claude reports: %@", text)
    }

    nonisolated static func findeClaude() -> URL? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let umgebung = ProcessInfo.processInfo.environment
        var kandidaten: [String] = []
        if let eigen = umgebung["CLAUDE_BIN"], !eigen.isEmpty { kandidaten.append(eigen) }
        kandidaten += (umgebung["PATH"] ?? "").split(separator: ":").map { "\($0)/claude" }
        kandidaten += ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        return kandidaten.first { fm.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    private static func umgebung(ohneZwischenspeicher: Bool) -> [String: String] {
        var u = ProcessInfo.processInfo.environment
        u.removeValue(forKey: "ANTHROPIC_API_KEY")
        u.removeValue(forKey: "ANTHROPIC_AUTH_TOKEN")
        u["CLAUDE_CODE_DISABLE_MODEL_ACCESS_FALLBACK"] = "1"
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let pfad = u["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        u["PATH"] = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", pfad].joined(separator: ":")
        if ohneZwischenspeicher {
            u["DISABLE_PROMPT_CACHING"] = "1"
            return u
        }
        u["CLAUDE_CODE_PROMPT_CACHE_TTL"] = "1h"
        u["CLAUDE_CODE_MESSAGES_PROMPT_CACHE_TTL"] = "5m"
        return u
    }
}

final class Zeilenpuffer: @unchecked Sendable {
    private var rest = Data()

    func anhaengen(_ daten: Data, ende: Bool) -> [String] {
        rest.append(daten)
        var zeilen: [String] = []
        while let i = rest.firstIndex(of: 0x0A) {
            zeilen.append(String(decoding: rest[rest.startIndex..<i], as: UTF8.self))
            rest.removeSubrange(rest.startIndex...i)
        }
        if ende, !rest.isEmpty {
            zeilen.append(String(decoding: rest, as: UTF8.self))
            rest.removeAll()
        }
        return zeilen
    }
}

enum Fehlerausgabe {
    private static let maxGroesse = 2_000_000

    static func anhaengen(_ daten: Data) {
        let datei = AppOrdner.protokoll.appendingPathComponent("claude-fehlerausgabe.log")
        let zeit = ISO8601DateFormatter().string(from: Date())
        var eintrag = Data("--- \(zeit)\n".utf8)
        eintrag.append(daten)
        if eintrag.last != 0x0A { eintrag.append(0x0A) }
        if let groesse = try? FileManager.default.attributesOfItem(atPath: datei.path)[.size] as? Int, groesse > maxGroesse {
            try? FileManager.default.removeItem(at: datei)
        }
        if let griff = try? FileHandle(forWritingTo: datei) {
            defer { try? griff.close() }
            _ = try? griff.seekToEnd()
            try? griff.write(contentsOf: eintrag)
        } else {
            FileManager.default.createFile(atPath: datei.path, contents: eintrag, attributes: [.posixPermissions: 0o600])
        }
    }
}
