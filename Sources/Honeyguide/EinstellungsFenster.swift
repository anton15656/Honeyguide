import AppKit
import SwiftUI

@MainActor
final class EinstellungsModell: ObservableObject {
    @Published var wahl = ClaudeVerbindung.wahl
    @Published var stufe = ModelChoice.effort
    @Published var hinweis: String?
    @Published var schieber: Double?
    @Published var markenfarbe = Einstellungen.markenfarbe
    @Published var erscheinungsbild = Einstellungen.erscheinungsbild
    @Published var kuerzel: [Einstellungen.Aufgabe: Tastenkuerzel] = [:]
    @Published var nimmtAuf: Einstellungen.Aufgabe?
    @Published var gehalten = ""
    @Published var meldung: [Einstellungen.Aufgabe: String] = [:]
    @Published var heute = Verbrauch.Summe()
    @Published var woche = Verbrauch.Summe()
    @Published var sprache = Sprachwahl.gespeichert

    var beimModell: ((ModelChoice) -> Void)?
    var beimStufe: ((String) -> Void)?
    var beimAufnehmen: ((Bool) -> [Einstellungen.Aufgabe: OSStatus])?

    private var monitor: Any?
    private var aufnahme = KuerzelAufnahme()

    func oeffnen() {
        hinweis = nil
        auffrischen()
        Task { await ModelCatalog.shared.refresh() }
    }

    func auffrischen() {
        auffrischenWahl()
        markenfarbe = Einstellungen.markenfarbe
        erscheinungsbild = Einstellungen.erscheinungsbild
        for a in Einstellungen.Aufgabe.allCases { kuerzel[a] = Einstellungen.kuerzel(a) }
        let mitternacht = Calendar.current.startOfDay(for: Date())
        heute = Verbrauch.zaehlen(seit: mitternacht, protokoll: AppOrdner.protokoll, journal: AppOrdner.journal)
        woche = Verbrauch.zaehlen(seit: mitternacht.addingTimeInterval(-6 * 86_400), protokoll: AppOrdner.protokoll, journal: AppOrdner.journal)
    }

    func spracheGewaehlt(_ w: Sprachwahl) { Sprachwahl.setzen(w) }

    func neuStarten() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.1; done; /usr/bin/open \"$0\"",
                       Bundle.main.bundlePath]
        guard (try? p.run()) != nil else { return }
        NSApp.terminate(nil)
    }

    func auffrischenWahl() {
        wahl = ClaudeVerbindung.wahl
        stufe = ModelChoice.effort
    }

    func katalogGeladen() { objectWillChange.send() }

    func modellGewaehlt(_ w: ModelChoice) {
        hinweis = nil
        beimModell?(w)
        auffrischenWahl()
    }

    func stufeGewaehlt(_ s: String) {
        guard s != ModelChoice.effort else { return }
        beimStufe?(s)
        auffrischenWahl()
    }

    func abgelehnt(_ e: ModelEntry) { hinweis = ModelMenu.refusal(e) }

    func adresseHinzufuegen() {
        let a = NSAlert()
        a.messageText = L("Custom address")
        a.informativeText = L("The address of a program for local models that speaks Ollama's or OpenAI's language, for example http://127.0.0.1:8081. An address outside this Mac gets your screen pictures.")
        let feld = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        feld.placeholderString = "http://127.0.0.1:8081"
        a.accessoryView = feld
        a.addButton(withTitle: L("Add"))
        a.addButton(withTitle: L("Cancel"))
        a.window.initialFirstResponder = feld
        guard a.runModal() == .alertFirstButtonReturn else { return }
        var adresse = feld.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        while adresse.hasSuffix("/") { adresse.removeLast() }
        if adresse.hasSuffix("/v1") { adresse.removeLast(3) }
        guard let u = URL(string: adresse), ["http", "https"].contains(u.scheme ?? ""), u.host != nil else {
            hinweis = L("“%@” isn't an address. It starts with http:// and names a computer and a port.", adresse)
            return
        }
        if !ModelCatalog.customAddresses.contains(adresse) { ModelCatalog.customAddresses.append(adresse) }
        Task {
            await ModelCatalog.shared.refreshLocal()
            if !ModelCatalog.shared.local.contains(where: { $0.address == adresse }) {
                hinweis = L("Nothing answers at %@ right now. Honeyguide keeps the address and looks again next time.", adresse)
            }
        }
    }

    func farbeWaehlen(_ name: String) {
        Einstellungen.markenfarbe = name
        markenfarbe = name
    }

    func erscheinungsbildGewaehlt(_ e: Einstellungen.Erscheinungsbild) {
        guard e != Einstellungen.erscheinungsbild else { return }
        Einstellungen.erscheinungsbild = e
    }

    func aufnehmen(_ a: Einstellungen.Aufgabe) {
        aufnahmeEnde()
        nimmtAuf = a
        meldung[a] = nil
        gehalten = ""
        aufnahme = KuerzelAufnahme()
        _ = beimAufnehmen?(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] e in
            let typ = e.type, code = e.keyCode, sonder = e.modifierFlags, zeit = e.timestamp
            let schlucken = MainActor.assumeIsolated { self?.taste(typ: typ, code: code, sonder: sonder, zeit: zeit) ?? false }
            return schlucken ? nil : e
        }
    }

    func aufnahmeAbbrechen() {
        aufnahmeEnde()
        _ = beimAufnehmen?(false)
    }

    func zuruecksetzen(_ a: Einstellungen.Aufgabe) {
        aufnahmeEnde()
        Einstellungen.kuerzelZuruecksetzen(a)
        meldung[a] = nil
        let abgelehnt = beimAufnehmen?(false) ?? [:]
        if abgelehnt[a] != nil { meldung[a] = L("macOS doesn't accept the shortcut right now.") }
        auffrischen()
    }

    private func aufnahmeEnde() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        nimmtAuf = nil
        gehalten = ""
    }

    private func taste(typ: NSEvent.EventType, code: UInt16, sonder alle: NSEvent.ModifierFlags, zeit: TimeInterval) -> Bool {
        guard let a = nimmtAuf else { return false }
        let ergebnis = typ == .keyDown ? aufnahme.taste(code: code, sonder: alle) : aufnahme.sonderwechsel(code: code, sonder: alle, zeit: zeit)
        gehalten = Tastenkuerzel.sondertasten(aufnahme.gehalten).map(\.zeichen).joined()
        switch ergebnis {
        case .weiter:
            if !aufnahme.gehalten.isEmpty { meldung[a] = nil }
        case .abbrechen:
            aufnahmeAbbrechen()
        case .genommen(let k):
            uebernehmen(k, fuer: a)
        case .meldung(let text):
            meldung[a] = text
        case .einmal(let t):
            let damals = aufnahme.ereignisse
            DispatchQueue.main.asyncAfter(deadline: .now() + DoppelTipp.maxPause + 0.1) { [weak self] in
                guard let self, self.nimmtAuf == a, self.aufnahme.nurEinmal(seit: damals) else { return }
                self.meldung[a] = L("Tapping %@ once is not enough.", t.zeichen) + " " + KuerzelAufnahme.hinweis
            }
        }
        return typ == .keyDown
    }

    private func uebernehmen(_ k: Tastenkuerzel, fuer a: Einstellungen.Aufgabe) {
        let alt = Einstellungen.kuerzel(a)
        if let andere = Einstellungen.Aufgabe.allCases.first(where: { $0 != a && Einstellungen.kuerzel($0) == k }) {
            meldung[a] = L("That's already the shortcut for “%@”.", andere.titel)
            return
        }
        guard Einstellungen.kuerzelSetzen(k, fuer: a) else { return }
        aufnahmeEnde()
        let abgelehnt = beimAufnehmen?(false) ?? [:]
        if abgelehnt[a] != nil {
            Einstellungen.kuerzelSetzen(alt, fuer: a)
            _ = beimAufnehmen?(false)
            meldung[a] = L("macOS doesn't accept %@, probably another app uses it already. %@ stays.", k.anzeige, alt.anzeige)
        } else {
            meldung[a] = nil
        }
        auffrischen()
    }
}

struct EinstellungsAnsicht: View {
    @ObservedObject var m: EinstellungsModell
    @ObservedObject var k: ModelCatalog = .shared

    private static var farbnamen: [String: String] { ["orange": L("Orange"), "blau": L("Blue"), "lila": L("Purple"), "gelb": L("Yellow"), "gruen": L("Green")] }
    private static var zahl: NumberFormatter {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Localization.locale
        return f
    }

    static func verbrauchText(_ s: Verbrauch.Summe) -> String {
        let mehr = zahl.string(from: s.mehr as NSNumber) ?? "\(s.mehr)", gesamt = zahl.string(from: s.gesamt as NSNumber) ?? "\(s.gesamt)"
        return s.aufrufe == 1 ? L("%@ tokens extra · of %@ in 1 call", mehr, gesamt)
                              : L("%@ tokens extra · of %@ in %ld calls", mehr, gesamt, s.aufrufe)
    }

    var body: some View {
        Form {
            Section {
                Picker(L("Menus and windows"), selection: $m.sprache) {
                    ForEach(Sprachwahl.allCases, id: \.self) { Text($0.titel).tag($0) }
                }
                .onChange(of: m.sprache) { _, neu in m.spracheGewaehlt(neu) }
                if m.sprache != Sprachwahl.beimStart {
                    LabeledContent {
                        Button(L("Restart Honeyguide")) { m.neuStarten() }
                    } label: {
                        Text(L("Takes effect when Honeyguide starts again.")).font(.callout).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text(L("Language"))
            } footer: {
                Text(L("Answers come in the language you ask in.")).font(.callout).foregroundStyle(.secondary)
            }

            Section {
                LabeledContent(L("Answers")) {
                    ModelPopup(catalog: k, current: m.wahl, choose: { m.modellGewaehlt($0) }, refused: { m.abgelehnt($0) },
                               address: { m.adresseHinzufuegen() })
                }
                if let h = m.hinweis { Text(h).font(.callout).foregroundStyle(.secondary) }
                stufenZeile
                programmZeile
            } header: {
                Text(L("Model"))
            } footer: {
                Text(L("How well Honeyguide works depends on the model you choose. A model on your Mac must see pictures, and your Mac must be strong enough to run it; then nothing leaves your Mac. The lists come from claude, codex and the programs on your Mac, so new models appear by themselves."))
                    .font(.callout).foregroundStyle(.secondary)
            }

            Section(L("Marks")) {
                LabeledContent(L("Mark color")) {
                    HStack(spacing: 10) {
                        ForEach(Einstellungen.markenfarben, id: \.self) { name in
                            Button { m.farbeWaehlen(name) } label: {
                                Circle()
                                    .fill(Color(nsColor: StiftFarbe.roh(name)))
                                    .frame(width: 20, height: 20)
                                    .overlay(Circle().strokeBorder(Color.primary.opacity(m.markenfarbe == name ? 0.85 : 0), lineWidth: 2).padding(-4))
                            }
                            .buttonStyle(.plain)
                            .help(Self.farbnamen[name] ?? name)
                            .accessibilityLabel(Self.farbnamen[name] ?? name)
                            .accessibilityAddTraits(m.markenfarbe == name ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 4)
                }
                Text(farbHinweis).font(.callout).foregroundStyle(.secondary)
                Picker(L("Appearance"), selection: $m.erscheinungsbild) {
                    ForEach(Einstellungen.Erscheinungsbild.allCases, id: \.self) { Text($0.titel).tag($0) }
                }
                .pickerStyle(.segmented)
                .onChange(of: m.erscheinungsbild) { _, neu in m.erscheinungsbildGewaehlt(neu) }
            }

            Section {
                ForEach(Einstellungen.Aufgabe.allCases, id: \.self) { a in
                    LabeledContent(a.titel) {
                        HStack(spacing: 8) {
                            if m.nimmtAuf == a {
                                Text(m.gehalten.isEmpty ? L("Press the new shortcut …") : "\(m.gehalten) …")
                                    .foregroundStyle(.secondary)
                                    .monospaced(!m.gehalten.isEmpty)
                                Button(L("Cancel")) { m.aufnahmeAbbrechen() }
                            } else {
                                Button((m.kuerzel[a] ?? a.standard).anzeige) { m.aufnehmen(a) }
                                    .font(.body.monospaced())
                                    .help(L("Click, then press the new shortcut"))
                                if (m.kuerzel[a] ?? a.standard) != a.standard {
                                    Button(L("Reset")) { m.zuruecksetzen(a) }
                                }
                            }
                        }
                    }
                    if let text = m.meldung[a] { Text(text).font(.callout).foregroundStyle(.red) }
                }
            } header: {
                Text(L("Shortcuts"))
            } footer: {
                Text(L("Tap a modifier key twice (⌃ ⌥ ⌘ ⇧), hold two or more together like ⌃⌥, or use a combination like ⌥⌘K. Esc stops recording."))
                    .font(.callout).foregroundStyle(.secondary)
            }

            Section {
                verbrauchZeile(L("Today"), m.heute)
                verbrauchZeile(L("Last 7 days"), m.woche)
            } header: {
                Text(L("Usage (extra only)"))
            } footer: {
                Text(L("Extra is everything except your own words and the text of the answers: the instructions for the model, the picture and the list from the screen, looking again, and the drawing commands. Estimated at 4 characters per token, without the magnifier. Counted from the log on your Mac."))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
    }

    private var farbHinweis: String {
        switch m.markenfarbe {
        case "blau": return L("Blue otherwise means “reference”. Orange takes over that meaning now.")
        case "gruen": return L("Green otherwise means “right”. Orange takes over that meaning now.")
        default: return L("Red stays “wrong”, green “right”, blue “reference”.")
        }
    }

    @ViewBuilder
    private var stufenZeile: some View {
        let stufen = k.levels(for: m.wahl)
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Thinking"))
            if let stufen, !stufen.isEmpty {
                let halte = [ModelChoice.auto] + stufen
                let wirklich = m.stufe == ModelChoice.auto ? ModelChoice.auto : (ModelChoice.level(chosen: m.stufe, auto: "low", supported: stufen) ?? ModelChoice.auto)
                let stelle = Double(halte.firstIndex(of: wirklich) ?? 0)
                Slider(value: Binding(get: { m.schieber ?? stelle }, set: { m.schieber = $0 }),
                       in: 0...Double(halte.count - 1), step: 1) {
                    EmptyView()
                } minimumValueLabel: {
                    Text(L("Automatic")).font(.caption)
                } maximumValueLabel: {
                    Text(verbatim: stufen.last ?? "").font(.caption)
                } onEditingChanged: { zieht in
                    guard !zieht, let s = m.schieber else { return }
                    m.schieber = nil
                    let i = min(max(Int(s.rounded()), 0), halte.count - 1)
                    DispatchQueue.main.async { m.stufeGewaehlt(halte[i]) }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity)
                erklaerung(stufenSatz(halte[min(max(Int((m.schieber ?? stelle).rounded()), 0), halte.count - 1)], gewaehlt: m.stufe))
            } else if stufen != nil {
                erklaerung(L("This model has no thinking levels Honeyguide can set; it decides itself."))
            } else {
                erklaerung(L("The levels appear when the list of models has come."))
            }
        }
    }

    private func erklaerung(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func stufenSatz(_ stufe: String, gewaehlt: String) -> String {
        if stufe == ModelChoice.auto { return L("Automatic: short for questions and the magnifier, long for guiding, as measured.") }
        var satz = L("“%@” for questions, the magnifier and guiding.", stufe)
        if gewaehlt != ModelChoice.auto, gewaehlt != stufe, m.schieber == nil {
            satz += " " + L("This model has no “%@”, so it thinks at “%@”.", gewaehlt, stufe)
        }
        return satz
    }

    @ViewBuilder
    private var programmZeile: some View {
        switch m.wahl.provider {
        case .claude: programmGefunden(codex: false, problem: k.claudeProblem)
        case .chatgpt: programmGefunden(codex: true, problem: k.chatgptProblem)
        case .local:
            if k.local.contains(where: { $0.address == m.wahl.server }) {
                Label(L("%@ runs at %@.", m.wahl.program ?? "", m.wahl.server ?? ""), systemImage: "checkmark.circle")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Label(L("%@ isn't running at %@ right now.", m.wahl.program ?? "", m.wahl.server ?? ""), systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder
    private func programmGefunden(codex: Bool, problem: String?) -> some View {
        let pfad = codex ? CodexKanal.findeCodex() : ClaudeVerbindung.findeClaude()
        let name = codex ? "codex" : "claude"
        if let pfad {
            Label(LocalizedStringKey(L("`%@` found: %@", name, pfad.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))), systemImage: "checkmark.circle")
                .font(.callout).foregroundStyle(.secondary)
        } else {
            Label(LocalizedStringKey(codex ? L("`codex` not found. Install OpenAI's Codex CLI and sign in once in Terminal with your ChatGPT account.")
                        : L("`claude` not found. Install Claude Code and sign in once in Terminal with `claude` and your Claude subscription.")),
                  systemImage: "exclamationmark.triangle")
                .font(.callout).foregroundStyle(.orange)
        }
    }

    private func verbrauchZeile(_ titel: String, _ s: Verbrauch.Summe) -> some View {
        LabeledContent(titel) {
            if s.aufrufe == 0 {
                Text(L("nothing yet")).foregroundStyle(.secondary)
            } else {
                Text(Self.verbrauchText(s))
                    .monospacedDigit()
            }
        }
    }
}

@MainActor
final class EinstellungsFenster {
    let modell = EinstellungsModell()
    private var fenster: NSWindow?

    func zeigen() {
        modell.oeffnen()
        if fenster == nil {
            let stil = Self.stil
            let f = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Self.breite, height: 600), styleMask: stil, backing: .buffered, defer: false)
            f.title = L("Honeyguide Settings")
            f.identifier = Aussehen.einstellungsKennung
            f.isReleasedWhenClosed = false
            let ansicht = NSHostingView(rootView: EinstellungsAnsicht(m: modell))
            ansicht.sizingOptions = []
            f.contentView = ansicht
            f.contentMinSize = NSSize(width: Self.breite, height: 320)
            f.contentMaxSize = NSSize(width: Self.breite, height: .greatestFiniteMagnitude)
            f.setContentSize(NSSize(width: Self.breite, height: Self.hoehe(fuer: modell, stil: stil, auf: NSScreen.main)))
            f.center()
            f.delegate = schliesser
            fenster = f
        }
        fenster?.appearance = Aussehen.appearance
        NSApp.activate()
        if fenster?.isMiniaturized == true { fenster?.deminiaturize(nil) }
        fenster?.makeKeyAndOrderFront(nil)
    }

    static let breite: CGFloat = 520
    static let stil: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]

    static func hoehe(fuer modell: EinstellungsModell, stil: NSWindow.StyleMask, auf schirm: NSScreen?) -> CGFloat {
        let messung = NSHostingView(rootView: EinstellungsAnsicht(m: modell).fixedSize(horizontal: false, vertical: true))
        let ganz = messung.fittingSize.height
        guard let frei = schirm?.visibleFrame.height else { return min(ganz, 600) }
        let titel = NSWindow.frameRect(forContentRect: .zero, styleMask: stil).height
        return max(320, min(ganz, frei - titel - 40))
    }

    private lazy var schliesser = Schliesser { [weak self] in self?.modell.aufnahmeAbbrechen() }

    private final class Schliesser: NSObject, NSWindowDelegate {
        let beimSchliessen: @MainActor () -> Void
        init(_ beimSchliessen: @escaping @MainActor () -> Void) { self.beimSchliessen = beimSchliessen }
        func windowWillClose(_ notification: Notification) { MainActor.assumeIsolated { beimSchliessen() } }
    }
}
