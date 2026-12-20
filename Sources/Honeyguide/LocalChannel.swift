import Foundation

@MainActor
protocol AnswerChannel: AnyObject {
    var zustand: String { get }
    var antwortetGerade: Bool { get }
    var runde: Int { get }
    var denkstufe: String? { get set }
    func starten()
    func fragen(_ inhalt: [[String: Any]], empfaenger: @escaping (ClaudeVerbindung.Ereignis) -> Void) -> String
    func unterbrechen()
    func neueRunde()
    func beenden()
}

@MainActor
final class LocalChannel: AnswerChannel {
    typealias Ereignis = ClaudeVerbindung.Ereignis

    nonisolated static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 600
        c.timeoutIntervalForResource = 1800
        c.waitsForConnectivity = false
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    private(set) var zustand: String
    var antwortetGerade: Bool { empfaenger != nil }
    private(set) var runde = 0
    var denkstufe: String?

    let wahl: ModelChoice
    private let anleitung: String
    private let contextLength: Int?
    private struct Nachricht { var role: String; var text: String; var bilder: [(typ: String, daten: String)] }
    private var verlauf: [Nachricht] = []
    private var empfaenger: ((Ereignis) -> Void)?
    private var aufgabe: Task<Void, Never>?
    private var frist: Task<Void, Never>?
    private var ergebnis = ClaudeVerbindung.Ergebnis()
    private var angefangen = false
    private var gedacht = 0
    private var generation = 0
    private let ersteAntwortFrist: Duration

    private var programm: String { wahl.program ?? L("the local program") }

    init(anleitung: String, wahl: ModelChoice, contextLength: Int?, ersteAntwortFrist: Duration = .seconds(120)) {
        self.anleitung = anleitung
        self.wahl = wahl
        self.contextLength = contextLength
        self.ersteAntwortFrist = ersteAntwortFrist
        zustand = L("ready (%@)", wahl.fullName)
    }

    func starten() {}

    @discardableResult
    func fragen(_ inhalt: [[String: Any]], empfaenger neu: @escaping (Ereignis) -> Void) -> String {
        if antwortetGerade { unterbrechen() }
        guard let server = wahl.server, let api = wahl.api else {
            neu(.fehler(L("The local model has no address. Choose it again in Settings.")))
            return "fehler"
        }
        var text: [String] = [], bilder: [(typ: String, daten: String)] = []
        for teil in inhalt {
            if teil["type"] as? String == "text" { text.append(teil["text"] as? String ?? "") }
            if let q = teil["source"] as? [String: Any], let d = q["data"] as? String { bilder.append((q["media_type"] as? String ?? "image/jpeg", d)) }
        }
        for i in verlauf.indices { verlauf[i].bilder = [] }
        verlauf.append(Nachricht(role: "user", text: text.joined(separator: "\n\n"), bilder: bilder))

        let need = Self.schaetzen(anleitung: anleitung, texte: verlauf.map(\.text), bilder: bilder.count)
        var body: [String: Any]
        let url: String
        switch api {
        case .ollama:
            let raum = Self.raum(need: need, max: contextLength)
            guard need <= raum else {
                verlauf.removeLast()
                neu(.fehler(L("The question doesn't fit into “%@”: it needs about %ld tokens, the model takes at most %ld.", wahl.name, need, raum)))
                return "fehler"
            }
            url = server + "/api/chat"
            body = ["model": wahl.model, "stream": true, "keep_alive": "10m", "options": ["num_ctx": raum],
                    "messages": [["role": "system", "content": anleitung]] + verlauf.map { n -> [String: Any] in
                        var m: [String: Any] = ["role": n.role, "content": n.text]
                        if !n.bilder.isEmpty { m["images"] = n.bilder.map(\.daten) }
                        return m
                    }]
        case .openai:
            url = server + "/v1/chat/completions"
            body = ["model": wahl.model, "stream": true, "stream_options": ["include_usage": true],
                    "messages": [["role": "system", "content": anleitung]] + verlauf.map { n -> [String: Any] in
                        guard !n.bilder.isEmpty else { return ["role": n.role, "content": n.text] }
                        return ["role": n.role, "content": [["type": "text", "text": n.text]] + n.bilder.map {
                            ["type": "image_url", "image_url": ["url": "data:\($0.typ);base64,\($0.daten)"]]
                        }]
                    }]
        }
        guard let u = URL(string: url), let daten = try? JSONSerialization.data(withJSONObject: body) else {
            verlauf.removeLast()
            neu(.fehler(L("The question couldn't be prepared.")))
            return "fehler"
        }
        var anfrage = URLRequest(url: u)
        anfrage.httpMethod = "POST"
        anfrage.setValue("application/json", forHTTPHeaderField: "Content-Type")
        anfrage.httpBody = daten

        empfaenger = neu
        ergebnis = ClaudeVerbindung.Ergebnis()
        ergebnis.modell = wahl.model
        ergebnis.kostenUSD = 0
        angefangen = false
        gedacht = 0
        generation += 1
        let meine = generation
        zustand = L("asking %@ …", wahl.fullName)
        aufgabe = Task { [weak self] in await self?.streamen(anfrage, api: api, generation: meine, need: need) }
        frist?.cancel()
        frist = Task { [weak self, ersteAntwortFrist] in
            try? await Task.sleep(for: ersteAntwortFrist)
            guard !Task.isCancelled, let self, self.generation == meine, !self.angefangen, self.empfaenger != nil else { return }
            self.aufgabe?.cancel()
            self.generation += 1
            self.verlauf.removeLast()
            self.abschliessen(.fehler(L("%@ didn't answer for %ld seconds. Please ask again.", self.wahl.fullName, Int(ersteAntwortFrist.components.seconds))))
        }
        return verlauf.count > 1 ? "lokal, Frage \(verlauf.count / 2 + 1) der Runde" : "lokal"
    }

    func unterbrechen() {
        guard empfaenger != nil else { return }
        aufgabe?.cancel()
        generation += 1
        ergebnis.abgebrochen = true
        if !ergebnis.text.isEmpty { verlauf.append(Nachricht(role: "assistant", text: ergebnis.text, bilder: [])) }
        abschliessen(.fertig(ergebnis))
    }

    func neueRunde() {
        aufgabe?.cancel()
        generation += 1
        abschliessen(.fehler(L("The round has ended.")))
        verlauf.removeAll()
        runde += 1
        zustand = L("ready (%@)", wahl.fullName)
    }

    func beenden() { neueRunde() }

    private func streamen(_ anfrage: URLRequest, api: ModelChoice.LocalAPI, generation meine: Int, need: Int) async {
        do {
            let (bytes, antwort) = try await Self.session.bytes(for: anfrage)
            let status = (antwort as? HTTPURLResponse)?.statusCode ?? 0
            if status >= 400 {
                var text = ""
                for try await zeile in bytes.lines { text += zeile; if text.count > 4000 { break } }
                guard meine == generation else { return }
                fehlschlag(satz(status: status, text: text, need: need))
                return
            }
            for try await zeile in bytes.lines {
                guard meine == generation else { return }
                if let fehler = zeileVerarbeiten(zeile, api: api) { fehlschlag(satz(status: status, text: fehler, need: need)); return }
            }
            guard meine == generation else { return }
            if !ergebnis.text.isEmpty { verlauf.append(Nachricht(role: "assistant", text: ergebnis.text, bilder: [])) }
            zustand = L("ready (%@)", wahl.fullName)
            abschliessen(.fertig(ergebnis))
        } catch {
            guard meine == generation, !Task.isCancelled else { return }
            fehlschlag(verbindungsSatz(error))
        }
    }

    private func zeileVerarbeiten(_ zeile: String, api: ModelChoice.LocalAPI) -> String? {
        var z = zeile.trimmingCharacters(in: .whitespaces)
        if api == .openai {
            guard z.hasPrefix("data:") else { return nil }
            z = String(z.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if z == "[DONE]" { return nil }
        }
        guard let d = z.data(using: .utf8), let m = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        if let f = m["error"] { return (f as? [String: Any])?["message"] as? String ?? (f as? String) ?? "\(f)" }
        var stueck = "", denken = ""
        switch api {
        case .ollama:
            let msg = m["message"] as? [String: Any]
            stueck = msg?["content"] as? String ?? ""
            denken = msg?["thinking"] as? String ?? ""
            if m["done"] as? Bool == true {
                ergebnis.eingabeToken = m["prompt_eval_count"] as? Int
                ergebnis.ausgabeToken = m["eval_count"] as? Int
            }
        case .openai:
            let delta = ((m["choices"] as? [[String: Any]])?.first)?["delta"] as? [String: Any]
            stueck = delta?["content"] as? String ?? ""
            denken = delta?["reasoning_content"] as? String ?? delta?["reasoning"] as? String ?? ""
            if let u = m["usage"] as? [String: Any] {
                ergebnis.eingabeToken = u["prompt_tokens"] as? Int
                ergebnis.ausgabeToken = u["completion_tokens"] as? Int
            }
        }
        if (!stueck.isEmpty || !denken.isEmpty) && !angefangen {
            angefangen = true
            frist?.cancel()
            empfaenger?(.angefangen)
        }
        if !denken.isEmpty {
            gedacht += denken.utf8.count
            empfaenger?(.denkt(gedacht / 4))
        }
        if !stueck.isEmpty {
            ergebnis.text += stueck
            empfaenger?(.text(stueck))
        }
        return nil
    }

    private func fehlschlag(_ satz: String) {
        if verlauf.last?.role == "user" { verlauf.removeLast() }
        zustand = satz
        abschliessen(.fehler(satz))
    }

    private func abschliessen(_ e: Ereignis) {
        frist?.cancel()
        guard let ziel = empfaenger else { return }
        empfaenger = nil
        ziel(e)
    }

    private func verbindungsSatz(_ error: Error) -> String {
        if let u = error as? URLError, [.cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .notConnectedToInternet, .timedOut].contains(u.code) {
            return L("%@ isn't running at %@. Start it and ask again.", programm, wahl.server ?? "")
        }
        if let u = error as? URLError, u.code == .appTransportSecurityRequiresSecureConnection {
            return L("macOS doesn't allow an unencrypted connection to %@. Use an address on this Mac or in your network.", wahl.server ?? "")
        }
        return L("%@ can't be reached: %@", programm, error.localizedDescription)
    }

    func satz(status: Int, text roh: String, need: Int) -> String {
        let text = Self.fehlertext(roh)
        let klein = text.lowercased()
        if klein.contains("image") && (klein.contains("support") || klein.contains("vision") || klein.contains("multimodal")) {
            return L("“%@” can't see pictures. Choose a model that does in Settings.", wahl.name)
        }
        if klein.contains("context") || klein.contains("n_ctx") || klein.contains("too long") || klein.contains("tokens to keep") {
            return L("The question doesn't fit into “%@”. Give the model more room (context length) in %@, at least %ld tokens.", wahl.name, programm, Self.raum(need: need, max: nil))
        }
        if status == 404 || (klein.contains("not found") && klein.contains("model")) {
            return L("“%@” isn't in %@ anymore. Choose another model in Settings.", wahl.name, programm)
        }
        return L("%@ reports: %@", programm, text.isEmpty ? "HTTP \(status)" : text)
    }

    nonisolated static func fehlertext(_ roh: String) -> String {
        if let d = roh.data(using: .utf8), let m = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            if let f = m["error"] as? [String: Any], let t = f["message"] as? String { return t }
            if let t = m["error"] as? String { return t }
            if let t = m["message"] as? String { return t }
        }
        return String(roh.prefix(300))
    }

    nonisolated static func schaetzen(anleitung: String, texte: [String], bilder: Int) -> Int {
        (anleitung.utf8.count + texte.reduce(0) { $0 + $1.utf8.count }) / 3 + bilder * 1_700 + 2_048
    }

    nonisolated static func raum(need: Int, max: Int?) -> Int {
        let stufe = need <= 16_384 ? 16_384 : need <= 32_768 ? 32_768 : 65_536
        return max.map { Swift.min(stufe, $0) } ?? stufe
    }
}
