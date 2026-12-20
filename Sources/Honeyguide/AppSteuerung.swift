import AppKit

@MainActor
final class LaufendeFrage {
    let frage: String
    let enter: TimeInterval
    var aufnahme: Aufnahme?
    var paketArt = ""
    var bausteine: [String] = []
    var paketZeichen = 0
    var geschickt = Set<Nachricht.Baustein>()
    var gesehen = Set<Int>()
    var gesendeteTexte: [String] = []
    var bekannteZeilen = 0
    var runde = 0
    var rueckblick = false
    var versuch = 0
    var nachtraege: [[String: Any]] = []
    var ergebnisse: [ClaudeVerbindung.Ergebnis] = []
    var sehenBereit: TimeInterval?
    var gesendet: TimeInterval?
    var startArt = ""
    var antwortBeginn: TimeInterval?
    var erstesWort: TimeInterval?
    var markiert: TimeInterval?
    var fertig: TimeInterval?
    var denkToken = 0
    var ersteStuecke: [[Any]] = []
    var rohtext = ""
    var zielGeklaert = false
    var stiftZeilen = 0
    var striche: [String] = []
    var stiftFehler: [String] = []
    var ersterStrich: TimeInterval?
    var schritte: [FuehrungsSchritt] = []
    var aktuell = -1
    var geblaettert = 0
    var fuehrungAus = false
    var wunsch: Int?
    var lupeStand = 0
    var lupeBefehl: StiftBefehl?
    var lupeInfo: [String: Any] = [:]
    var mitStand = false
    var fruehereSchritte: [FuehrungsSchritt] = []
    var ebeneBeginn = 0
    var ebenen = 0
    var versuchVorEbene = 0

    init(frage: String, enter: TimeInterval) {
        self.frage = frage
        self.enter = enter
    }

    func ms(_ zeitpunkt: TimeInterval?) -> Int? {
        zeitpunkt.map { Int((($0 - enter) * 1000).rounded()) }
    }
}

@MainActor
final class AppSteuerung: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let kuerzel = Kuerzelwaechter()
    private let feld = Eingabefenster()
    private let claude = ClaudeVerbindung()
    private let lupe = Lupe()
    private var stift = Stift()
    private var stiftLage: StiftLage?
    private var stiftBefehle: [StiftBefehl] = []
    private var stiftRuhigBis = 0
    private var fuehrung: Task<Void, Never>?
    private var nachzeichnen: Task<Void, Never>?
    private var imEditor = false
    private let bruecke = Bruecke()
    private let protokoll = Protokoll()
    private var symbol: NSStatusItem?
    private var vorneApp: NSRunningApplication?
    private var aufnahme: Task<Aufnahme, Never>?
    private var aufnahmeBenutzt = false
    private var frage: LaufendeFrage?
    private var aufgewachtUm: Date?
    private var beobachter: [Any] = []
    private var wissen = Nachricht.RundenWissen()
    private var wissenRunde = -1
    private var letzterWechsel: (frage: String, antwort: String, zeit: Date)?
    private static let rueckblickBis: TimeInterval = 30 * 60

    private var begleitung: Begleitlauf?
    private var begleitMarke: Begleitmarke?
    private var begleitModell: Begleitmodell?
    private var begleitOhr: Eingabefuehler?
    private var begleitStart = Date()
    private var begleitFremd: NSRunningApplication?
    private var wartendesZiel: String?

    private let zettel = Zettel()
    private var zettelFuer = -1
    private var klickOhr: Eingabefuehler?
    private var wartetAufKlick: (frage: LaufendeFrage, schritt: Int, ziel: CGRect)?
    private var fensterWache: Task<Void, Never>?
    private var urAufnahme: Aufnahme?
    private var nurVerschoben = true
    private var ankerJetzt: [String: String] = [:]

    private var aussehenStand = ""
    private let schnipsel = Schnipsel()
    private var feldlage = Feldlage()
    private let einstellungen = EinstellungsFenster()

    private static var stiftAn: Bool {
        get { !UserDefaults.standard.bool(forKey: "StiftAus") }
        set { UserDefaults.standard.set(!newValue, forKey: "StiftAus") }
    }
    private static var jetzt: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    private static let gebaut = Bundle.main.object(forInfoDictionaryKey: "HoneyguideGebaut") as? String ?? "?"

    func applicationDidFinishLaunching(_ notification: Notification) {
        symbolAufbauen()
        feld.beimAbschicken = { [weak self] text in self?.abschicken(text) }
        feld.beimSchliessen = { [weak self] in self?.schliessen() }
        feld.beimBlaettern = { [weak self] richtung in
            guard let self, let f = self.frage else { return }
            self.springe(zu: f.aktuell + richtung, fuer: f)
        }
        feld.beimWaehlen = { [weak self] schritt in
            guard let self, let f = self.frage else { return }
            self.springe(zu: schritt, fuer: f)
        }
        zettel.modell.beimBlaettern = { [weak self] richtung in
            guard let self, let f = self.frage else { return }
            self.springe(zu: f.aktuell + richtung, fuer: f)
        }
        zettel.modell.beimWaehlen = { [weak self] schritt in
            guard let self, let f = self.frage else { return }
            self.zettel.modell.alle = false
            self.zettelFuer = -1
            self.springe(zu: schritt, fuer: f)
        }
        zettel.modell.beimUmschalten = { [weak self] in
            guard let self, let f = self.frage else { return }
            self.zettel.modell.alle.toggle()
            self.zettelFuer = -1
            self.textZeigen(f)
        }
        feld.beimBegleiten = { [weak self] text in self?.begleitungWuenschen(text) }
        feld.beimSatz = { [weak self] satz in self?.satzGeklickt(satz) }
        feld.beimErlauben = { [weak self] in self?.erlaubenGeklickt() }
        feld.beimVorbild = { [weak self] in
            guard let self else { return }
            self.begleitung?.begleiter.vorbildSetzen(self.feld.vorbild?.jpeg)
            self.protokoll.schreiben(["art": "vorbild", "was": self.feld.vorbild == nil ? "entfernt" : "gesetzt",
                                      "begleitung": self.begleitung != nil, "bytes": self.feld.vorbild?.jpeg.count ?? 0])
        }
        kuerzel.beim(.rufen) { [weak self] zeit in self?.kuerzelRufen(zeit) }
        kuerzel.beim(.ausblenden) { [weak self] _ in self?.ausblendenUmschalten(weg: "kürzel") }
        kuerzel.starten()
        schnipsel.beimKlick = { [weak self] in self?.rufen(tastenZeit: nil, weg: "schnipsel") }
        Ausblenden.beimWechsel = { [weak self] aus in self?.ausblendenGewechselt(aus) }
        einstellungen.modell.beimModell = { [weak self] w in self?.modellWaehlen(w) }
        einstellungen.modell.beimStufe = { [weak self] s in self?.stufeWaehlen(s) }
        einstellungen.modell.beimAufnehmen = { [weak self] an in
            guard let self else { return [:] }
            if an { self.kuerzel.beenden() } else { self.kuerzel.starten() }
            return self.kuerzel.abgelehnt
        }
        beobachter.append(NotificationCenter.default.addObserver(forName: Einstellungen.geaendert, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.aussehenAuffrischen()
                guard self.einstellungen.modell.nimmtAuf == nil else { return }
                self.kuerzel.starten()
            }
        })
        beobachter.append(NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.aussehenAuffrischen() } }
        })
        aussehenStand = Self.aussehenJetzt
        claude.starten()
        lupe.starten()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            await ModelCatalog.shared.refresh()
            self?.einstellungen.modell.katalogGeladen()
        }
        bruecke.beiAenderung = { [weak self] was, ordner in
            self?.protokoll.schreiben(["art": "bruecke", "was": was, "ordner": ordner ?? "", "fenster": self?.bruecke.anzahlFenster ?? 0])
        }
        bruecke.starten()
        Sehen.weckeFreigegebeneElectronApps()
        Task.detached(priority: .utility) { Sehen.texterkennungAufwaermen() }
        systemBeobachten()
        let bedienungshilfen = AXIsProcessTrusted()
        protokoll.schreiben(["art": "start", "bedienungshilfen": bedienungshilfen,
                             "bildschirmaufnahme": CGPreflightScreenCaptureAccess(),
                             "version": Self.version, "gebaut": Self.gebaut, "ort": Bundle.main.bundlePath])
        if !bedienungshilfen { aufBedienungshilfenWarten() }
        if !bedienungshilfen || !CGPreflightScreenCaptureAccess() { erlaubnisFuehrung.start() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        begleitung?.beenden(weg: "app_beendet")
        begleitOhr?.beenden()
        begleitModell?.beenden()
        claude.beenden()
        lupe.beenden()
    }

    private func kuerzelRufen(_ zeit: TimeInterval?) {
        if feld.isVisible, feld.isKeyWindow, !feld.klapptEin {
            protokoll.schreiben(["art": "schliessen", "weg": "kürzel", "app": vorneApp?.localizedName ?? "?"])
            schliessen()
            return
        }
        rufen(tastenZeit: zeit, weg: zeit == nil ? "kombination" : nil)
    }

    private func rufen(tastenZeit: TimeInterval?, weg: String? = nil) {
        Ausblenden.einblenden()
        let vorne = NSWorkspace.shared.frontmostApplication
        if vorne?.processIdentifier != ProcessInfo.processInfo.processIdentifier { vorneApp = vorne }
        if let b = begleitung {
            b.feldAuf()
            feldPlatzFuerBegleitung()
            feld.freigabeFragen(b.fremd)
        } else if wartendesZiel == nil {
            feld.freigabeFragen(nil)
        }
        feld.zeigen()
        let warAmRand = feldlage.zustand == .amRand
        feldlageMelden(.rufen)
        if warAmRand, let f = frage, !f.fuehrungAus, f.aktuell >= 0, zettel.isVisible {
            feld.schuetze(stift.schrittStellen + stift.schrittSchilder)
            zettelFuer = -1
            textZeigen(f)
        }
        var eintrag: [String: Any] = ["art": "rufen", "app": vorneApp?.localizedName ?? "?", "weg": weg ?? (tastenZeit == nil ? "menü" : "kürzel")]
        if let tastenZeit { eintrag["feld_ms"] = Int(((Self.jetzt - tastenZeit) * 1000).rounded()) }
        protokoll.schreiben(eintrag)
        aufnahmeStarten()
    }

    private func aufnahmeStarten() {
        aufnahmeBenutzt = false
        guard let app = vorneApp else {
            aufnahme = nil
            return
        }
        let pid = app.processIdentifier
        let name = app.localizedName ?? "?"
        let kennung = app.bundleIdentifier
        let erlaubt = Sehen.darfHinsehen(kennung)
        let mitBruecke: Bruecke? = (kennung == "com.microsoft.VSCode" && bruecke.istVerbunden) ? bruecke : nil
        aufnahme = Task {
            guard erlaubt else {
                var a = Aufnahme()
                a.appName = name
                a.bundleID = kennung
                a.erlaubt = false
                return a
            }
            return await Sehen.aufnehmen(pid: pid, appName: name, bundleID: kennung, bruecke: mitBruecke)
        }
    }

    private func abschicken(_ eingabe: String) {
        let text = eingabe.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard let b = begleitung else {
            frageStellen(text, stand: nil)
            return
        }
        let stand = b.begleiter.stand.fuerAntwort()
        switch b.senden(text) {
        case .frage: frageStellen(text, stand: stand)
        case .satz(let satz): satzErledigt(satz, weg: "getippt")
        }
    }

    private func frageStellen(_ text: String, stand aufgabenstand: String?) {
        stiftWegraeumen()
        feldlageMelden(.neueFrage)
        if aufnahmeBenutzt || aufnahme == nil { aufnahmeStarten() }
        aufnahmeBenutzt = true
        let neue = LaufendeFrage(frage: text, enter: Self.jetzt)
        neue.mitStand = aufgabenstand != nil
        let vorbild = feld.vorbild?.jpeg
        if begleitung == nil, vorbild != nil { feld.vorbildSetzen(nil) }
        frage = neue
        feld.antwortBeginnt()
        let aufgabe = aufnahme
        Task {
            let gesehen = await aufgabe?.value
            guard self.frage === neue else { return }
            neue.aufnahme = gesehen
            neue.sehenBereit = Self.jetzt
            var stand = L("thinking …")
            if let hinweise = gesehen?.hinweise, !hinweise.isEmpty { stand += " (\(hinweise.joined(separator: "; ")))" }
            if gesehen?.erlaubt == false { stand = L("thinking … (I don't look into %@)", gesehen?.appName ?? L("this app")) }
            self.feld.status(stand)
            let neueRunde = self.wissenRunde != self.claude.rundenNummer
            if neueRunde {
                self.wissen = Nachricht.RundenWissen()
                self.wissenRunde = self.claude.rundenNummer
            }
            var paket = Nachricht.paket(frage: text, aufnahme: gesehen, wissen: self.wissen)
            if neueRunde, let w = self.letzterWechsel, Date().timeIntervalSince(w.zeit) < Self.rueckblickBis {
                paket = Nachricht.mitRueckblick(paket, frage: w.frage, antwort: w.antwort)
                neue.rueckblick = true
            }
            if let aufgabenstand { paket = Nachricht.mitStand(paket, stand: aufgabenstand) }
            if let vorbild { paket = Nachricht.mitVorbild(paket, jpeg: vorbild) }
            neue.paketArt = paket.art
            neue.geschickt = paket.geschickt
            neue.gesehen = paket.gesehen
            neue.gesendeteTexte = [paket.text]
            neue.bekannteZeilen = paket.bekannt.count
            neue.bausteine = paket.geschickt.map(\.rawValue).sorted()
            neue.paketZeichen = paket.text.count
            self.senden(paket.inhalt, fuer: neue)
            neue.runde = self.claude.rundenNummer
            neue.gesendet = Self.jetzt
            self.denkAnzeigePlanen(neue)
        }
    }

    private func denkAnzeigePlanen(_ f: LaufendeFrage) {
        let versuch = f.versuch
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            guard f === self.frage, f.versuch == versuch, f.erstesWort == nil else { return }
            self.feld.status(L("thinking it through, a question like this usually takes 5–10 seconds …"))
        }
    }

    private func senden(_ inhalt: [[String: Any]], fuer f: LaufendeFrage) {
        f.versuch += 1
        let versuch = f.versuch
        let art = claude.fragen(inhalt) { ereignis in
            self.verarbeiten(ereignis, fuer: f, versuch: versuch)
        }
        if versuch == 1 { f.startArt = art }
    }

    private func verarbeiten(_ ereignis: ClaudeVerbindung.Ereignis, fuer f: LaufendeFrage, versuch: Int) {
        guard versuch == f.versuch else {
            if case .fertig(let ergebnis) = ereignis { f.ergebnisse.append(ergebnis) }
            return
        }
        let aktuell = f === frage
        switch ereignis {
        case .angefangen:
            if f.antwortBeginn == nil { f.antwortBeginn = Self.jetzt }
        case .denkt(let anzahl):
            f.denkToken = anzahl
        case .text(let stueck):
            if f.erstesWort == nil { f.erstesWort = Self.jetzt }
            if f.ersteStuecke.count < 6, let ms = f.ms(Self.jetzt) { f.ersteStuecke.append([ms, stueck]) }
            f.rohtext += stueck
            if !f.zielGeklaert { ersteZeilePruefen(f, amEnde: false) }
            if f.zielGeklaert && versuch == f.versuch {
                stiftLesen(f, amEnde: false)
                if aktuell { fuehrungAktualisieren(f, amEnde: false) }
            }
        case .fertig(let ergebnis):
            f.ergebnisse.append(ergebnis)
            if f.rohtext.isEmpty { f.rohtext = ergebnis.text }
            if !f.zielGeklaert { ersteZeilePruefen(f, amEnde: true) }
            guard versuch == f.versuch else { return }
            stiftLesen(f, amEnde: true)
            f.fertig = Self.jetzt
            if !ergebnis.abgebrochen, f.runde == wissenRunde, f.runde == claude.rundenNummer {
                wissen.merken(f.aufnahme, texte: f.gesendeteTexte)
            }
            if !ergebnis.abgebrochen { letzterWechsel = (f.frage, Self.nurText(f.rohtext), Date()) }
            if aktuell {
                let antwort = Self.nurText(f.rohtext)
                let nurBrauche = antwort.isEmpty && f.rohtext.uppercased().contains("BRAUCHE:")
                if nurBrauche {
                    feld.zeigeAntwort(L("I'm missing part of the screen to answer reliably. Please ask again."))
                    feld.status(zusammenfassung(f, abgebrochen: ergebnis.abgebrochen))
                } else {
                    fuehrungAktualisieren(f, amEnde: true)
                    statusNachFuehrung(f)
                }
            }
            protokollieren(f, fehler: nil)
        case .fehler(let meldung):
            if aktuell {
                fuehrung?.cancel()
                f.fuehrungAus = true
                feld.zeigeAntwort(meldung)
                feld.status("")
            }
            protokollieren(f, fehler: meldung)
        }
    }

    private func nachlegen(_ teile: [Nachricht.Baustein], code: [Nachricht.CodeWunsch], grund: String, ersteZeile: String, fuer f: LaufendeFrage) {
        guard let a = f.aufnahme else { return }
        f.geschickt.formUnion(teile.filter { $0 != .code })
        if Nachricht.ganzeDatei(code, aufnahme: a) { f.geschickt.insert(.code) }
        let nachtragText = Nachricht.nachtragText(Set(teile), code: code, aufnahme: a)
        f.gesehen.formUnion(Nachricht.gesehen(in: nachtragText))
        f.gesendeteTexte.append(nachtragText)
        f.nachtraege.append(["teile": teile.map(\.rawValue), "grund": grund, "erste_zeile": ersteZeile, "ms": f.ms(Self.jetzt) ?? 0])
        f.rohtext = ""
        f.erstesWort = nil
        f.ersteStuecke = []
        feld.status(L("getting more of the screen (%@) …", teile.map(Self.anzeigeName).joined(separator: ", ")))
        senden(Nachricht.nachtrag(Set(teile), code: code, aufnahme: a), fuer: f)
        denkAnzeigePlanen(f)
    }

    private static func anzeigeName(_ b: Nachricht.Baustein) -> String {
        switch b {
        case .liste: return L("buttons and menus")
        case .bild: return L("picture")
        case .text: return L("text on screen")
        case .code: return L("code")
        case .terminal: return L("terminal")
        }
    }

    private func ersteZeilePruefen(_ f: LaufendeFrage, amEnde: Bool) {
        let text = f.rohtext.drop { $0.isWhitespace }
        let zeilenende = text.firstIndex(of: "\n") ?? ((amEnde || text.count > 200) ? text.endIndex : nil)
        guard let zeilenende else { return }
        let ersteZeile = text[..<zeilenende].filter { $0 != "*" && $0 != "`" }.trimmingCharacters(in: .whitespaces)
        if f === frage, f.versuch - f.versuchVorEbene < 3,
           let fehlt = Nachricht.nachtragNoetig(ersteZeile: ersteZeile, geschickt: f.geschickt, gesehen: f.gesehen, aufnahme: f.aufnahme) {
            nachlegen(fehlt.teile, code: fehlt.code, grund: fehlt.grund, ersteZeile: ersteZeile, fuer: f)
            return
        }
        f.zielGeklaert = true
        lupeStarten(ersteZeile: ersteZeile, fuer: f)
    }

    private func lupeStarten(ersteZeile: String, fuer f: LaufendeFrage) {
        guard f === frage, let befehl = StiftSprache.lesen(ersteZeile) else { return }
        f.lupeInfo["erste"] = befehl.sicherheit ?? "ohne"
        guard Lupe.noetig(befehl), let a = f.aufnahme else { return }
        f.lupeStand = 1
        let start = Self.jetzt
        Task {
            let e = await self.lupe.pruefen(befehl, aufnahme: a, gesucht: f.frage)
            f.lupeBefehl = e.befehl
            f.lupeInfo.merge(e.info) { _, neu in neu }
            f.lupeInfo["stufe"] = e.stufe
            f.lupeInfo["ab_erster_zeile_ms"] = Int(((Self.jetzt - start) * 1000).rounded())
            f.lupeStand = 2
            self.lupeAnwenden(f)
        }
    }

    private func lupeAnwenden(_ f: LaufendeFrage) {
        for i in f.schritte.indices where i >= f.ebeneBeginn {
            for j in f.schritte[i].striche.indices {
                if i == f.ebeneBeginn, j == 0, f.lupeStand == 2, let b = f.lupeBefehl {
                    f.schritte[i].striche[j] = b
                } else {
                    f.schritte[i].striche[j] = Lupe.nurErste(f.schritte[i].striche[j])
                }
            }
        }
    }

    private func fuehrungAktualisieren(_ f: LaufendeFrage, amEnde: Bool) {
        f.schritte = f.fruehereSchritte + Fuehrung.schritte(aus: f.rohtext, amEnde: amEnde)
        lupeAnwenden(f)
        if f.fuehrungAus || !Self.stiftAn {
            feld.zeigeSchritte(f.schritte, aktuell: max(f.aktuell, 0), schreibtNoch: !amEnde, alle: true)
            if !amEnde { feld.status(L("writing …")) }
            return
        }
        if f.schritte.isEmpty { return }
        if let w = f.wunsch, w < f.schritte.count {
            f.wunsch = nil
            springe(zu: w, fuer: f)
        } else if f.aktuell < 0, fuehrung == nil {
            fuehrung = Task { [weak self] in await self?.schrittZeigen(0, fuer: f) }
        } else if f.aktuell >= 0 {
            textZeigen(f)
        }
        statusNachFuehrung(f)
    }

    private func textZeigen(_ f: LaufendeFrage) {
        guard f.aktuell >= 0, f.aktuell < f.schritte.count else { return }
        if !f.fuehrungAus {
            zettelZeigen(f)
            return
        }
        feld.zeigeSchritte(f.schritte, aktuell: f.aktuell, schreibtNoch: f.fertig == nil, wartet: f.wunsch != nil)
    }

    private func schrittZeigen(_ i: Int, fuer f: LaufendeFrage) async {
        guard f === frage, i < f.schritte.count else { return }
        f.aktuell = i
        stift.daempfen()
        stiftRuhigBis = stiftBefehle.count
        if imEditor {
            bruecke.imEditorWegraeumen()
            imEditor = false
        }
        var n = 0
        while !Task.isCancelled, f === frage, f.aktuell == i, i < f.schritte.count, i >= f.ebeneBeginn {
            let schritt = f.schritte[i]
            if i == f.ebeneBeginn, n == 0, f.lupeStand == 1, !schritt.striche.isEmpty {
                feld.status(L("taking a closer look …"))
                try? await Task.sleep(for: .milliseconds(30))
                continue
            }
            if n < schritt.striche.count {
                await zeichne(schritt.striche[n], fuer: f, fliegen: n == 0)
                n += 1
                try? await Task.sleep(for: .milliseconds(70))
            } else if !schritt.text.isEmpty || schritt.geschlossen || f.fertig != nil {
                break
            } else {
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
        guard !Task.isCancelled, f === frage, f.aktuell == i else { return }
        let anzahl = i < f.schritte.count && i >= f.ebeneBeginn ? f.schritte[i].striche.count : 0
        feld.schuetze(anzahl > 0 ? stift.schrittStellen + stift.schrittSchilder : [])
        textZeigen(f)
        fensterWacheStarten()
    }

    private func springe(zu ziel: Int, fuer f: LaufendeFrage) {
        guard ziel >= 0, ziel != f.aktuell else { return }
        guard ziel < f.schritte.count else {
            if f.fertig == nil, ziel == f.schritte.count {
                f.wunsch = ziel
                textZeigen(f)
            } else if let w = wartetAufKlick, w.frage === f, ziel == f.schritte.count {
                weiterNachKlick(f, weg: "knopf")
            }
            return
        }
        f.geblaettert += 1
        f.wunsch = nil
        protokoll.schreiben(["art": "blaettern", "von": f.aktuell, "nach": ziel, "schritte": f.schritte.count])
        fuehrung?.cancel()
        if f.fuehrungAus {
            f.aktuell = ziel
            textZeigen(f)
            return
        }
        stift.wegraeumen()
        stiftBefehle = f.schritte[min(f.ebeneBeginn, ziel)..<ziel].flatMap(\.striche)
        stiftRuhigBis = stiftBefehle.count
        if let lage = stiftLage {
            stift.sofort = true
            for b in stiftBefehle { zeichneJetzt(b, lage) }
            stift.sofort = false
        }
        f.aktuell = ziel
        textZeigen(f)
        fuehrung = Task { [weak self] in
            await self?.schrittZeigen(ziel, fuer: f)
            if let self { self.statusNachFuehrung(f) }
        }
    }

    private func statusNachFuehrung(_ f: LaufendeFrage) {
        guard f === frage else { return }
        if f.fertig != nil {
            feld.status(f.ergebnisse.last.map { zusammenfassung(f, abgebrochen: $0.abgebrochen) } ?? "")
        } else {
            feld.status(L("writing …"))
        }
    }

    private func stiftLesen(_ f: LaufendeFrage, amEnde: Bool) {
        let zeilen = f.rohtext.components(separatedBy: "\n")
        let fertig = amEnde ? zeilen.count : zeilen.count - 1
        guard fertig > f.stiftZeilen else { return }
        for zeile in zeilen[f.stiftZeilen..<fertig] {
            let sauber = zeile.trimmingCharacters(in: .whitespaces)
            guard sauber.hasPrefix("✎"), let befehl = StiftSprache.lesen(sauber) else {
                if sauber.hasPrefix("✎"), !sauber.contains("nichts") { f.stiftFehler.append("nicht verstanden: \(sauber)") }
                continue
            }
            _ = befehl
            f.striche.append(String(sauber.dropFirst().trimmingCharacters(in: .whitespaces)))
        }
        f.stiftZeilen = fertig
    }

    private func zeichne(_ b: StiftBefehl, fuer f: LaufendeFrage, fliegen: Bool = false) async {
        guard f === frage, let a = f.aufnahme, Self.stiftAn else { return }
        if stiftLage == nil {
            stiftLage = StiftLage(aufnahme: a, raster: CodeRaster.kalibrieren(lage: a.vscode, texte: a.rohText))
            stift = Stift(hellerHintergrund: Sehen.istHell(a.bildJPEG))
            stift.bezug = a.fensterRahmen
            stift.schablone = true
            stift.unruhe = Self.unruhe(a)
            stift.inhalt = Inhalt(aufnahme: a, unruhe: stift.unruhe)
        }
        if let lage = stiftLage, lage.raster == nil, lage.aufnahme.vscode?.datei != nil, b.anker.contains(where: { $0.hasPrefix("c") }) {
            do {
                for auftrag in try lage.editorAuftraege(b) where await !bruecke.imEditorZeichnen(auftrag) { f.stiftFehler.append("Brücke hat nicht gezeichnet: \(auftrag)") }
                imEditor = true
                if f.ersterStrich == nil { f.ersterStrich = Self.jetzt; f.markiert = Self.jetzt }
            } catch {
                f.stiftFehler.append("\(error)")
            }
            return
        }
        var befehl = b
        let zeilen = befehl.anker.compactMap(StiftLage.codeZeile)
        if let lage = stiftLage, let datei = lage.aufnahme.vscode?.datei, befehl.anker.contains(where: { !lage.istSichtbar(anker: $0) }) {
            guard fliegen else {
                stiftBefehle.append(befehl)
                return
            }
            stift.wegraeumen()
            let platz = max(8, (lage.raster?.sichtbarBis ?? 20) - (lage.raster?.sichtbarVon ?? 0) - 2)
            let von = zeilen.min() ?? 1, bis = zeilen.max() ?? 1
            if bis - von > platz, befehl.art == "pfeil", befehl.anker.count == 2 {
                let text = befehl.texte.first.map { L("%@ (from line %ld)", $0, von) } ?? L("comes from line %ld", von)
                befehl = StiftBefehl(art: "notiz", anker: [befehl.anker[1]], texte: [text], farbe: befehl.farbe)
                _ = await bruecke.zeigen(pfad: datei.pfad, von: bis, bis: bis)
            } else {
                _ = await bruecke.zeigen(pfad: datei.pfad, von: von, bis: bis)
            }
            try? await Task.sleep(for: .milliseconds(380))
            await stiftNeuAufnehmen()
            guard f === frage, !Task.isCancelled else { return }
        }
        guard let lage = stiftLage else { return }
        let hauptHoehe = NSScreen.screens.first?.frame.height ?? 0
        stift.meide = [CGRect(x: feld.frame.minX, y: hauptHoehe - feld.frame.maxY, width: feld.frame.width, height: feld.frame.height)]
        if fliegen, let anker = uebersetzt(befehl)?.anker.first, let ziel = try? lage.rahmen(anker) {
            let dauer = stift.zeigeHin(ziel)
            if dauer > 0 {
                try? await Task.sleep(for: .seconds(dauer * 0.75))
                guard f === frage, !Task.isCancelled else { return }
            }
        }
        if let fehler = zeichneJetzt(befehl, lage) {
            f.stiftFehler.append(fehler)
        } else {
            stiftBefehle.append(befehl)
            if f.ersterStrich == nil { f.ersterStrich = Self.jetzt; f.markiert = Self.jetzt }
            feld.schuetze(stift.schrittStellen + stift.schrittSchilder)
        }
    }

    private func stiftNeuAufnehmen(nurVerschoben verschoben: Bool = false) async {
        guard let alt = stiftLage, let app = vorneApp else { return }
        let neu = await Sehen.aufnehmen(pid: app.processIdentifier, appName: alt.aufnahme.appName, bundleID: alt.aufnahme.bundleID, bruecke: bruecke.istVerbunden ? bruecke : nil)
        if let vorher = alt.aufnahme.vscode?.datei, let nachher = neu.vscode?.datei,
           vorher.pfad != nachher.pfad || vorher.zeilen.map(\.text) != nachher.zeilen.map(\.text) {
            stiftWegraeumen()
            return
        }
        var a = alt.aufnahme
        if frage != nil {
            if urAufnahme == nil { urAufnahme = alt.aufnahme }
            nurVerschoben = nurVerschoben && verschoben
            ankerJetzt = [:]
            a = neu
            stift.unruhe = Self.unruhe(neu)
            stift.inhalt = Inhalt(aufnahme: neu, unruhe: stift.unruhe)
        } else {
            a.vscode = neu.vscode
            a.rohText = neu.rohText
            a.fensterRahmen = neu.fensterRahmen
        }
        stiftLage = StiftLage(aufnahme: a, raster: CodeRaster.kalibrieren(lage: neu.vscode, texte: neu.rohText))
        stift.bezug = neu.fensterRahmen
        stiftNeuZeichnen()
        if let f = frage, !f.fuehrungAus {
            zettelFuer = -1
            textZeigen(f)
        }
    }

    private func stiftNeuZeichnen() {
        stift.wegraeumen()
        stift.sofort = true
        if let lage = stiftLage {
            for b in stiftBefehle.prefix(stiftRuhigBis) { zeichneJetzt(b, lage) }
            stift.daempfen()
            for b in stiftBefehle.dropFirst(stiftRuhigBis) { zeichneJetzt(b, lage) }
        }
        stift.sofort = false
    }

    private static var aussehenJetzt: String { "\(Aussehen.dunkel)|\(Einstellungen.markenfarbe)" }

    private func aussehenAuffrischen() {
        let jetzt = Self.aussehenJetzt
        guard jetzt != aussehenStand else { return }
        aussehenStand = jetzt
        Aussehen.anwenden()
        feld.farbenAuffrischen()
        schnipsel.farbenAuffrischen()
        begleitMarke?.auffrischen()
        guard !stiftBefehle.isEmpty, stiftLage != nil, !imEditor else { return }
        stiftNeuZeichnen()
        if let f = frage, f.aktuell >= 0 { textZeigen(f) }
    }

    private func inhaltBewegtSich() {
        guard !stiftBefehle.isEmpty else { return }
        stift.wegraeumen()
        nachzeichnen?.cancel()
        guard stiftLage?.raster != nil || frage != nil else {
            stiftBefehle = []
            return
        }
        nachzeichnen = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(320))
            guard !Task.isCancelled else { return }
            await self?.stiftNeuAufnehmen()
        }
    }

    private func stiftWegraeumen() {
        fuehrung?.cancel()
        fuehrung = nil
        zettel.weg()
        zettelFuer = -1
        klickWartenBeenden()
        fensterWache?.cancel()
        fensterWache = nil
        urAufnahme = nil
        nurVerschoben = true
        ankerJetzt = [:]
        if let f = frage, !f.schritte.isEmpty, !f.fuehrungAus {
            f.fuehrungAus = true
            feldlageMelden(.antwortImFeld)
            feld.schritteAusserhalb(false)
            feld.schuetze([])
            feld.zeigeSchritte(f.schritte, aktuell: max(f.aktuell, 0), schreibtNoch: f.fertig == nil, alle: true)
            if f.fertig != nil, let e = f.ergebnisse.last { feld.status(zusammenfassung(f, abgebrochen: e.abgebrochen)) }
        }
        nachzeichnen?.cancel()
        stift.wegraeumen()
        stift.zeigerVergessen()
        stiftLage = nil
        stiftBefehle = []
        stiftRuhigBis = 0
        if imEditor {
            bruecke.imEditorWegraeumen()
            imEditor = false
        }
    }

    private static func unruhe(_ a: Aufnahme) -> Unruhe? {
        guard let jpeg = a.bildJPEG, let q = CGImageSourceCreateWithData(jpeg as CFData, nil), let bild = CGImageSourceCreateImageAtIndex(q, 0, nil) else { return nil }
        return Unruhe.aus(bild: bild, rahmen: a.fensterRahmen)
    }

    private func uebersetzt(_ b: StiftBefehl) -> StiftBefehl? {
        guard let ur = urAufnahme, let jetzt = stiftLage?.aufnahme else { return b }
        var n = b
        n.anker = []
        for a in b.anker {
            let j: String
            if let gemerkt = ankerJetzt[a] {
                j = gemerkt
            } else {
                j = Wiederfinden.anker(a, alt: ur, neu: jetzt, nurVerschoben: nurVerschoben) ?? ""
                ankerJetzt[a] = j
            }
            if j.isEmpty { return nil }
            n.anker.append(j)
        }
        return n
    }

    @discardableResult
    private func zeichneJetzt(_ b: StiftBefehl, _ lage: StiftLage) -> String? {
        guard let n = uebersetzt(b) else { return "nicht wiedergefunden: \(b.anker.joined(separator: " "))" }
        return stift.zeichne(n, lage: lage)
    }

    private func schirmOben() -> CGRect {
        let hauptHoehe = NSScreen.screens.first?.frame.height ?? 0
        let mitte = NSPoint(x: stift.bezug.midX, y: hauptHoehe - stift.bezug.midY)
        let schirm = NSScreen.screens.first { $0.frame.contains(mitte) } ?? NSScreen.main ?? NSScreen.screens[0]
        let v = schirm.visibleFrame
        return CGRect(x: v.minX, y: hauptHoehe - v.maxY, width: v.width, height: v.height)
    }

    private func obenLinks(_ r: NSRect) -> CGRect {
        let hauptHoehe = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: r.minX, y: hauptHoehe - r.maxY, width: r.width, height: r.height)
    }

    private func zettelZeigen(_ f: LaufendeFrage) {
        let m = zettel.modell
        let neuerSchritt = zettelFuer != f.aktuell
        m.nummeriert = true
        m.karten = f.schritte.enumerated().map { Erklaerung.karte(aus: $0.element, nummer: $0.offset, amEnde: f.fertig != nil || $0.offset < f.schritte.count - 1) }
        m.aktuell = min(max(f.aktuell, 0), max(m.karten.count - 1, 0))
        m.schreibtNoch = f.fertig == nil
        m.wartetAufNaechsten = f.wunsch != nil
        feld.schritteAusserhalb(true)
        guard !m.karten.isEmpty else {
            zettel.weg()
            return
        }
        if f.fertig != nil, f.aktuell == f.schritte.count - 1, f.aktuell >= f.ebeneBeginn,
           let z = f.schritte[f.aktuell].striche.first(where: { $0.art == "zuerst" }),
           !(wartetAufKlick?.frage === f && wartetAufKlick?.schritt == f.aktuell) {
            klickWartenStarten(f, z)
        }
        m.wartetAufKlick = wartetAufKlick?.frage === f && wartetAufKlick?.schritt == f.aktuell
        let schirm = schirmOben()
        let feldRahmen = obenLinks(feld.frame)
        var inhalt = stift.inhalt
        if let a = stiftLage?.aufnahme, f.schritte.indices.contains(f.aktuell) { inhalt?.wichtig = Inhalt.erwaehnt(f.schritte[f.aktuell].text, in: a) }
        let meide = (feld.isVisible && !feld.klapptEin ? [feldRahmen] : []) + [Schnipsel.rahmenOben(in: schirm)]
        var p = Platzgeber(unruhe: stift.unruhe, schirm: schirm, hart: stift.gezeichnet, belegt: stift.schrittSchilder + stift.schrittLinien, meide: meide, inhalt: inhalt)
        if !neuerSchritt, zettel.isVisible {
            let alt = zettel.rahmenOben
            let k = CGRect(x: alt.minX, y: alt.minY, width: alt.width, height: min(ZettelAnsicht.hoehe(m), schirm.height - 24))
            var nurDieser = p
            nurDieser.hart = stift.schrittStellen
            if p.frei(k) || nurDieser.frei(k) {
                zettel.zeigen(bei: k, animiert: false)
                return
            }
        }
        let groessen = zettel.groessen(schirm: schirm)
        var ziel = p.zettel(groessen, nahe: stift.schrittStellen, ohneZiel: feldRahmen)
        if ziel == nil {
            p.hart = stift.schrittStellen
            ziel = p.zettel(groessen, nahe: stift.schrittStellen, ohneZiel: feldRahmen)
        }
        if ziel == nil {
            p.belegt = []
            ziel = p.zettel(groessen, nahe: stift.schrittStellen, ohneZiel: feldRahmen)
        }
        let g = groessen.first ?? CGSize(width: 520, height: 200)
        let k = ziel ?? CGRect(x: min(max(feldRahmen.minX, schirm.minX + 8), schirm.maxX - g.width - 8),
                               y: min(feldRahmen.maxY + 10, schirm.maxY - g.height - 8), width: g.width, height: g.height)
        zettelFuer = f.aktuell
        zettel.zeigen(bei: k, animiert: true)
        feldlageMelden(.antwortSteht(feldUnveraendert: feld.eingabeText == f.frage))
    }

    private func klickWartenStarten(_ f: LaufendeFrage, _ z: StiftBefehl) {
        klickWartenBeenden()
        guard let lage = stiftLage, let jetzt = uebersetzt(z), let anker = jetzt.anker.first, let ziel = try? lage.rahmen(anker) else { return }
        wartetAufKlick = (f, f.aktuell, ziel)
        let ohr = Eingabefuehler()
        ohr.beiEingabe = { [weak self] e in
            guard let self, !Ausblenden.aktiv, let w = self.wartetAufKlick, w.frage === self.frage, e.art == .klick,
                  w.ziel.insetBy(dx: -40, dy: -40).contains(e.ort) else { return }
            self.weiterNachKlick(w.frage, weg: "klick")
        }
        ohr.starten()
        klickOhr = ohr
        protokoll.schreiben(["art": "zuerst_wartet", "schritt": f.aktuell])
    }

    private func klickWartenBeenden() {
        klickOhr?.beenden()
        klickOhr = nil
        wartetAufKlick = nil
        zettel.modell.wartetAufKlick = false
    }

    private func weiterNachKlick(_ f: LaufendeFrage, weg: String) {
        guard let w = wartetAufKlick, w.frage === f, f === frage else { return }
        let was = f.schritte[w.schritt].striche.first { $0.art == "zuerst" }?.texte.first ?? "Klick"
        klickWartenBeenden()
        fensterWache?.cancel()
        fensterWache = nil
        protokoll.schreiben(["art": "zuerst", "weg": weg, "ebene": f.ebenen + 1])
        stift.wegraeumen()
        f.fruehereSchritte = f.schritte
        f.ebeneBeginn = f.schritte.count
        f.ebenen += 1
        f.versuchVorEbene = f.versuch
        f.rohtext = ""
        f.stiftZeilen = 0
        f.zielGeklaert = false
        f.fertig = nil
        f.lupeStand = 0
        f.lupeBefehl = nil
        f.wunsch = f.ebeneBeginn
        stiftLage = nil
        stiftBefehle = []
        stiftRuhigBis = 0
        urAufnahme = nil
        nurVerschoben = true
        ankerJetzt = [:]
        zettel.modell.schreibtNoch = true
        zettel.modell.wartetAufNaechsten = true
        feld.status(L("looking again …"))
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            guard f === self.frage, let app = NSWorkspace.shared.frontmostApplication ?? self.vorneApp else { return }
            if app.processIdentifier != ProcessInfo.processInfo.processIdentifier { self.vorneApp = app }
            guard let vorne = self.vorneApp else { return }
            let mitBruecke: Bruecke? = (vorne.bundleIdentifier == "com.microsoft.VSCode" && self.bruecke.istVerbunden) ? self.bruecke : nil
            let neu = await Sehen.aufnehmen(pid: vorne.processIdentifier, appName: vorne.localizedName ?? "?", bundleID: vorne.bundleIdentifier, bruecke: mitBruecke)
            guard f === self.frage else { return }
            f.aufnahme = neu
            let paket = Nachricht.nachKlick(frage: f.frage, was: was, aufnahme: neu)
            f.geschickt = paket.geschickt
            f.gesehen = paket.gesehen
            f.gesendeteTexte.append(paket.text)
            self.senden(paket.inhalt, fuer: f)
            self.feld.status(L("thinking …"))
            self.denkAnzeigePlanen(f)
        }
    }

    private func fensterWacheStarten() {
        guard fensterWache == nil, let app = vorneApp else { return }
        let pid = app.processIdentifier
        fensterWache = Task { [weak self] in
            var zuletzt: CGRect?
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                guard let self, !Task.isCancelled, let lage = self.stiftLage, self.frage != nil else { continue }
                guard let jetzt = Sehen.fokusFenster(pid: pid)?.rahmen else { continue }
                let vorher = lage.aufnahme.fensterRahmen
                if abs(jetzt.minX - vorher.minX) < 1, abs(jetzt.minY - vorher.minY) < 1, abs(jetzt.width - vorher.width) < 1, abs(jetzt.height - vorher.height) < 1 {
                    zuletzt = nil
                    continue
                }
                self.stift.wegraeumen()
                if zuletzt != jetzt {
                    zuletzt = jetzt
                    continue
                }
                zuletzt = nil
                await self.stiftNeuAufnehmen(nurVerschoben: abs(jetzt.width - vorher.width) < 1 && abs(jetzt.height - vorher.height) < 1)
            }
        }
    }

    private static func nurText(_ text: String) -> String {
        let zeilen = text.components(separatedBy: "\n").filter { zeile in
            let sauber = zeile.trimmingCharacters(in: .whitespaces).filter { $0 != "*" && $0 != "`" }
            return !sauber.hasPrefix("✎") && !sauber.uppercased().hasPrefix("BRAUCHE:")
        }
        return zeilen.joined(separator: "\n").replacingOccurrences(of: "\n\n\n+", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func schliessen() {
        feldlageMelden(.schliessen)
        if claude.antwortetGerade { claude.unterbrechen() }
        feld.orderOut(nil)
        stiftWegraeumen()
        frage = nil
        wartendesZiel = nil
        feld.freigabeFragen(nil)
        begleitung?.schliessen()
    }

    private func feldlageMelden(_ e: Feldlage.Ereignis) {
        let vorher = feldlage.zustand
        let jetzt = feldlage.melden(e)
        guard vorher != jetzt else { return }
        switch jetzt {
        case .amRand: feldAnDenRand()
        case .offen, .zu: schnipsel.weg()
        }
    }

    private func feldAnDenRand() {
        let hauptHoehe = NSScreen.screens.first?.frame.height ?? 0
        let mitte = NSPoint(x: stift.bezug.midX, y: hauptHoehe - stift.bezug.midY)
        let schirm = (stiftLage != nil ? NSScreen.screens.first { $0.frame.contains(mitte) } : nil) ?? feld.screen ?? NSScreen.main ?? NSScreen.screens[0]
        let sicht = schirm.visibleFrame
        protokoll.schreiben(["art": "feld", "was": "an_den_rand"])
        feld.einklappen(zu: Schnipsel.rahmen(in: sicht)) { [weak self] in
            guard let self, self.feldlage.zustand == .amRand else { return }
            self.schnipsel.zeigen(in: sicht)
        }
    }

    private func ausblendenUmschalten(weg: String) {
        protokoll.schreiben(["art": "ausblenden", "an": !Ausblenden.aktiv, "weg": weg])
        Ausblenden.umschalten()
    }

    private func ausblendenGewechselt(_ aus: Bool) {
        guard let b = begleitung else { return }
        if aus { b.begleiter.anhalten(.ausgeblendet) } else { b.begleiter.loesen(.ausgeblendet) }
    }

    private func begleitungWuenschen(_ eingabe: String) {
        let ziel = eingabe.trimmingCharacters(in: .whitespacesAndNewlines)
        guard begleitung == nil, !ziel.isEmpty else { return }
        guard let app = vorneApp, !app.isTerminated, let kennung = app.bundleIdentifier else {
            feld.zeigeAntwort(L("I don't know which app you're working in. Click into it once, then call me again."))
            return
        }
        guard Sehen.darfHinsehen(kennung) else {
            wartendesZiel = ziel
            feld.freigabeFragen(app.localizedName ?? kennung, start: true)
            return
        }
        begleitungStarten(ziel, app: app)
    }

    private func erlaubenGeklickt() {
        let app = wartendesZiel != nil ? vorneApp : (begleitFremd ?? vorneApp)
        guard let app, let kennung = app.bundleIdentifier else { return }
        Sehen.freigeben(kennung, true)
        Sehen.weckeAuf(app)
        protokoll.schreiben(["art": "freigabe_app", "app": kennung, "an": true, "weg": "feld"])
        feld.freigabeFragen(nil)
        if let ziel = wartendesZiel {
            wartendesZiel = nil
            begleitungStarten(ziel, app: app)
        } else if let b = begleitung {
            begleitFremd = nil
            b.programm(app.localizedName ?? kennung, erlaubt: true)
            schliessen()
        }
    }

    private func begleitungStarten(_ ziel: String, app: NSRunningApplication) {
        guard begleitung == nil else { return }
        guard let anleitung = Begleittext.anleitung() else {
            feld.zeigeAntwort(L("The instructions for guiding are missing from the app (Resources/begleiten.md)."))
            return
        }
        feldlageMelden(.schliessen)
        if claude.antwortetGerade { claude.unterbrechen() }
        feld.orderOut(nil)
        stiftWegraeumen()
        frage = nil
        feld.freigabeFragen(nil)

        let modell = Begleitmodell(anleitung: anleitung)
        modell.starten()
        let marke = Begleitmarke()
        let quelle = Bildschirmquelle(darfSehen: { Sehen.darfHinsehen($0.bundleIdentifier) })
        let journal = Journal(ziel: ziel, programm: app.localizedName ?? "")
        let lauf = Begleitlauf(ziel: ziel, quelle: quelle, modell: modell, journal: journal, flaeche: marke)
        if let vorbild = feld.vorbild?.jpeg { lauf.begleiter.vorbildSetzen(vorbild) }
        marke.beimKopieren = { [weak self, weak lauf] in
            lauf?.kopiert()
            self?.protokoll.schreiben(["art": "begleitung", "was": "kopiert"])
        }
        let ohr = Eingabefuehler()
        ohr.beiEingabe = { [weak lauf] e in lauf?.eingabe(e) }
        ohr.enterErkennen = { [weak lauf] in lauf?.begleiter.enterGefragt ?? false }
        ohr.starten()
        lauf.beiMeldung = { [weak self] _ in
            guard let self, self.feld.isVisible else { return }
            self.feldPlatzFuerBegleitung()
        }
        begleitung = lauf
        begleitMarke = marke
        begleitModell = modell
        begleitOhr = ohr
        begleitStart = Date()
        begleitFremd = nil
        feld.begleitungZeigen(true)
        let schirm = Fuehler.lage(pid: app.processIdentifier, appName: "", bundleID: nil).schirm
        marke.status(Markenfuehrung.siehtHin, schirm: schirm, lebendig: true)
        protokoll.schreiben(["art": "begleitung", "was": "start", "ziel": ziel, "app": app.localizedName ?? "?", "journal": journal.ordner.lastPathComponent])
        Task {
            let ende = await lauf.laufen()
            self.begleitungEnde(lauf, ende)
        }
    }

    private func begleitungEnde(_ lauf: Begleitlauf, _ ende: Begleiter.Ende) {
        guard begleitung === lauf else { return }
        begleitOhr?.beenden()
        begleitModell?.beenden()
        let marke = begleitMarke
        begleitung = nil
        begleitMarke = nil
        begleitModell = nil
        begleitOhr = nil
        feld.vorbildSetzen(nil)
        begleitFremd = nil
        feld.begleitungZeigen(false)
        if feld.isVisible { feld.freigabeFragen(nil) }
        var eintrag: [String: Any] = ["art": "begleitung", "was": "ende", "karten": lauf.karten, "dauer_s": rund(Date().timeIntervalSince(begleitStart), 1)]
        switch ende {
        case .fertig: eintrag["grund"] = "fertig"
        case .abgebrochen: eintrag["grund"] = "abgebrochen"
        case .fehler(let meldung):
            eintrag["grund"] = "fehler"
            eintrag["meldung"] = meldung
        }
        protokoll.schreiben(eintrag)
        Task {
            switch ende {
            case .fertig:
                try? await Task.sleep(for: .seconds(4))
            case .fehler(let meldung):
                marke?.status(L("Honeyguide stops: %@", meldung), schirm: lauf.fuehrung.lage?.schirm ?? Begleitmarke.schirmUnterMaus())
                try? await Task.sleep(for: .seconds(5))
            case .abgebrochen:
                break
            }
            marke?.wegraeumen()
        }
    }

    private func satzGeklickt(_ satz: Begleitsatz) {
        guard let b = begleitung else { return }
        _ = b.knopf(satz)
        satzErledigt(satz, weg: "knopf")
    }

    private func satzErledigt(_ satz: Begleitsatz, weg: String) {
        protokoll.schreiben(["art": "begleitung", "was": "satz", "satz": satz.rawValue, "weg": weg])
        if satz == .pause, begleitung?.gespraech.fensterOffen == true { return }
        schliessen()
    }

    private func feldPlatzFuerBegleitung() {
        guard let marke = begleitMarke else { return }
        let p = marke.platzBedarf
        feld.meide(ring: p.ring, karte: p.karte)
    }

    private func begleitungProgramm(_ app: NSRunningApplication) {
        guard let b = begleitung, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        let erlaubt = Sehen.darfHinsehen(app.bundleIdentifier)
        begleitFremd = erlaubt ? nil : app
        b.programm(app.localizedName ?? app.bundleIdentifier ?? "?", erlaubt: erlaubt)
        if feld.isVisible, wartendesZiel == nil { feld.freigabeFragen(b.fremd) }
    }

    private static let dollarProFensterProzent = 0.13

    private func zusammenfassung(_ f: LaufendeFrage, abgebrochen: Bool) -> String {
        func komma(_ zahl: Double, _ stellen: Int) -> String {
            String(format: "%.\(stellen)f", locale: Localization.locale, zahl)
        }
        var teile: [String] = []
        if f.markiert != nil { teile.append(L("marked after %@ s", komma(Double(f.ms(f.markiert) ?? 0) / 1000, 1))) }
        teile.append(L("done after %@ s", komma(Double(f.ms(f.fertig) ?? 0) / 1000, 1)))
        if let ein = Self.summe(f, \.eingabeToken), let aus = Self.summe(f, \.ausgabeToken) {
            let neu = ein - (Self.summe(f, \.cacheGelesen) ?? 0) + aus
            teile.append(L("%@ tokens", neu.formatted(.number.locale(Localization.locale))))
        }
        if let dollar = Self.kosten(f) {
            teile.append(L("about %@ %% of the 5-hour window", komma(dollar / Self.dollarProFensterProzent, 2)))
        }
        if !f.nachtraege.isEmpty { teile.append(L("with follow-up")) }
        if abgebrochen { teile.append(L("cancelled")) }
        return teile.joined(separator: " · ")
    }

    private static func summe(_ f: LaufendeFrage, _ feld: KeyPath<ClaudeVerbindung.Ergebnis, Int?>) -> Int? {
        let werte = f.ergebnisse.compactMap { $0[keyPath: feld] }
        return werte.isEmpty ? nil : werte.reduce(0, +)
    }

    private static func kosten(_ f: LaufendeFrage) -> Double? {
        let werte = f.ergebnisse.compactMap(\.kostenUSD)
        return werte.isEmpty ? nil : werte.reduce(0, +)
    }

    private func protokollieren(_ f: LaufendeFrage, fehler: String?) {
        var d: [String: Any] = ["art": "frage", "frage": f.frage, "start": f.startArt, "antwort": f.rohtext,
                                "striche": f.striche, "stift_fehler": f.stiftFehler, "stift_an": Self.stiftAn, "denk_token": f.denkToken,
                                "paket": f.paketArt, "bausteine": f.bausteine, "paket_zeichen": f.paketZeichen, "bekannte_zeilen": f.bekannteZeilen, "rueckblick": f.rueckblick,
                                "nachtrag": f.nachtraege, "aufrufe": f.ergebnisse.count,
                                "schritte": f.schritte.count, "geblaettert": f.geblaettert]
        d["sehen_ms"] = f.ms(f.sehenBereit)
        d["gesendet_ms"] = f.ms(f.gesendet)
        d["antwort_beginn_ms"] = f.ms(f.antwortBeginn)
        d["erstes_wort_ms"] = f.ms(f.erstesWort)
        d["erster_strich_ms"] = f.ms(f.ersterStrich)
        d["markiert_ms"] = f.ms(f.markiert)
        d["fertig_ms"] = f.ms(f.fertig)
        d["erste_stuecke"] = f.ersteStuecke
        if f.mitStand { d["begleitung"] = true }
        if !f.lupeInfo.isEmpty { d["lupe"] = f.lupeInfo }
        if let aufgewachtUm { d["seit_aufwachen_s"] = Int(Date().timeIntervalSince(aufgewachtUm)) }
        if let a = f.aufnahme {
            d["nachricht_zeichen"] = Nachricht.zeichen(aufnahme: a)
            d["app"] = a.appName
            d["erlaubt"] = a.erlaubt
            d["sehen_teile_ms"] = a.dauer
            d["elemente"] = a.elemente.count
            d["elemente_besucht"] = a.besuchteElemente
            d["textzeilen"] = a.textzeilen.count
            d["bruecke"] = a.vscode != nil
            d["codezeilen"] = a.vscode?.datei?.zeilen.count ?? 0
            d["bild_px"] = "\(Int(a.bildGroesse.width))x\(Int(a.bildGroesse.height))"
            d["hinweise"] = a.hinweise
        }
        if let e = f.ergebnisse.last {
            d["modell"] = e.modell
            d["eingabe_token"] = Self.summe(f, \.eingabeToken)
            d["cache_gelesen"] = Self.summe(f, \.cacheGelesen)
            d["cache_geschrieben"] = Self.summe(f, \.cacheGeschrieben)
            d["cache_5m"] = Self.summe(f, \.cache5m)
            d["cache_1h"] = Self.summe(f, \.cache1h)
            d["ausgabe_token"] = Self.summe(f, \.ausgabeToken)
            d["kosten_usd"] = Self.kosten(f)
            d["fuenf_stunden"] = e.fuenfStunden
            d["woche"] = e.woche
            d["abgebrochen"] = e.abgebrochen
        }
        if let fehler { d["fehler"] = fehler }
        protokoll.schreiben(d)
    }

    private func systemBeobachten() {
        let mitteilungen = NSWorkspace.shared.notificationCenter
        beobachter.append(mitteilungen.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.aufgewachtUm = Date() }
        })
        beobachter.append(mitteilungen.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] mitteilung in
            let app = mitteilung.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let self, let app else { return }
                Sehen.weckeAuf(app)
                if app.processIdentifier != self.vorneApp?.processIdentifier, app.processIdentifier != ProcessInfo.processInfo.processIdentifier { self.stiftWegraeumen() }
                self.begleitungProgramm(app)
            }
        })
        beobachter.append(mitteilungen.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { mitteilung in
            let app = mitteilung.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { if let app { Sehen.weckeAuf(app) } }
        })
        if let klicken = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.feldlageMelden(.klickWoanders) }
        }) {
            beobachter.append(klicken)
        }
        if let scrollen = NSEvent.addGlobalMonitorForEvents(matching: [.scrollWheel], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.inhaltBewegtSich() }
        }) {
            beobachter.append(scrollen)
        }
        if let tippen = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown], handler: { [weak self] ereignis in
            let nurKuerzel = ereignis.modifierFlags.contains(.command) || ereignis.modifierFlags.contains(.control)
            let nurAnsicht = (115...126).contains(ereignis.keyCode) && ereignis.keyCode != 117 && ereignis.keyCode != 118
            MainActor.assumeIsolated {
                if nurAnsicht { self?.inhaltBewegtSich() } else if !nurKuerzel { self?.stiftWegraeumen() }
            }
        }) {
            beobachter.append(tippen)
        }
    }

    private lazy var erlaubnisFuehrung: PermissionGuide = {
        let f = PermissionGuide()
        f.log = { [weak self] in self?.protokoll.schreiben($0) }
        f.origin = { [weak self] in self?.symbol?.button?.window?.frame }
        return f
    }()
    private var wartetAufBedienungshilfen = false

    private func aufBedienungshilfenWarten() {
        guard !wartetAufBedienungshilfen else { return }
        wartetAufBedienungshilfen = true
        Task {
            while !AXIsProcessTrusted() { try? await Task.sleep(for: .seconds(1.5)) }
            wartetAufBedienungshilfen = false
            kuerzel.starten()
            Sehen.weckeFreigegebeneElectronApps()
            protokoll.schreiben(["art": "freigabe", "bedienungshilfen": true])
        }
    }

    private func symbolAufbauen() {
        let s = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        s.button?.image = Aussehen.vogel(hoehe: 16) ?? NSImage(systemSymbolName: "sparkle", accessibilityDescription: "Honeyguide")
        let menue = NSMenu()
        menue.delegate = self
        s.menu = menue
        symbol = s
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if let vorne = NSWorkspace.shared.frontmostApplication, vorne.processIdentifier != ProcessInfo.processInfo.processIdentifier { vorneApp = vorne }
        menu.removeAllItems()
        menu.addItem(eintrag(L("Ask a question (%@)", Einstellungen.kuerzel(.rufen).inWorten), #selector(menueRufen)))
        menu.addItem(eintrag(Ausblenden.aktiv ? L("Show again (%@)", Einstellungen.kuerzel(.ausblenden).inWorten)
                                              : L("Hide everything (%@)", Einstellungen.kuerzel(.ausblenden).inWorten), #selector(menueAusblenden)))
        if let b = begleitung {
            let ziel = b.ziel.count > 60 ? String(b.ziel.prefix(59)) + "…" : b.ziel
            menu.addItem(eintrag(L("Guiding: %@", ziel), nil))
            menu.addItem(eintrag(L("Stop guiding"), #selector(menueBegleitungBeenden)))
        }
        menu.addItem(.separator())
        let hilfen = AXIsProcessTrusted()
        menu.addItem(eintrag(hilfen ? L("Accessibility: allowed") : L("Allow Accessibility …"),
                             hilfen ? nil : #selector(menueBedienungshilfen)))
        let aufnahmeOk = CGPreflightScreenCaptureAccess()
        menu.addItem(eintrag(aufnahmeOk ? L("Screen Recording: allowed") : L("Allow Screen Recording …"),
                             aufnahmeOk ? nil : #selector(menueBildschirmaufnahme)))
        let fenster = bruecke.anzahlFenster
        menu.addItem(eintrag(fenster > 0 ? L("VS Code bridge: connected (%ld windows)", fenster) : L("VS Code bridge: not connected"), nil))
        menu.addItem(eintrag("\(ClaudeVerbindung.wahl.fullName): \(claude.zustand)", nil))
        if let app = vorneApp, let kennung = app.bundleIdentifier {
            let an = Sehen.darfHinsehen(kennung)
            let e = eintrag(an ? L("Stop looking into “%@”", app.localizedName ?? kennung) : L("Allow looking into “%@” (pictures go to %@)", app.localizedName ?? kennung, ClaudeVerbindung.anbieter), #selector(menueFreigabe(_:)))
            e.representedObject = kennung
            menu.addItem(e)
        }
        menu.addItem(.separator())
        let jetzt = ClaudeVerbindung.wahl
        for w in ModelChoice.addingRecent(jetzt, to: ModelChoice.recent) {
            let e = eintrag(L("Model: %@", w.fullName), #selector(menueModell(_:)))
            e.representedObject = try? JSONEncoder().encode(w)
            e.state = w.sameModel(as: jetzt) ? .on : .off
            menu.addItem(e)
        }
        menu.addItem(eintrag(L("More models and thinking level …"), #selector(menueEinstellungen)))
        menu.addItem(.separator())
        let schalter = eintrag(L("Pen draws"), #selector(menueStift))
        schalter.state = Self.stiftAn ? .on : .off
        menu.addItem(schalter)
        menu.addItem(eintrag(L("Start a new round"), #selector(menueNeueRunde)))
        menu.addItem(eintrag(L("Show log in Finder"), #selector(menueProtokoll)))
        menu.addItem(.separator())
        let einst = eintrag(L("Settings …"), #selector(menueEinstellungen))
        einst.keyEquivalent = ","
        menu.addItem(einst)
        menu.addItem(eintrag(L("Version %@, built %@", Self.version, Self.gebaut), nil))
        menu.addItem(eintrag(L("Quit Honeyguide"), #selector(menueBeenden)))
    }

    private func eintrag(_ titel: String, _ aktion: Selector?) -> NSMenuItem {
        let e = NSMenuItem(title: titel, action: aktion, keyEquivalent: "")
        e.target = aktion == nil ? nil : self
        e.isEnabled = aktion != nil
        return e
    }

    @objc private func menueRufen() { rufen(tastenZeit: nil) }
    @objc private func menueBegleitungBeenden() {
        protokoll.schreiben(["art": "begleitung", "was": "satz", "satz": "Beenden", "weg": "menü"])
        begleitung?.beenden(weg: "menü")
    }
    @objc private func menueBedienungshilfen() { aufBedienungshilfenWarten(); erlaubnisFuehrung.start() }
    @objc private func menueBildschirmaufnahme() { erlaubnisFuehrung.start() }
    @objc private func menueNeueRunde() {
        letzterWechsel = nil
        claude.neueRunde()
    }
    @objc private func menueModell(_ sender: NSMenuItem) {
        guard let d = sender.representedObject as? Data, let w = try? JSONDecoder().decode(ModelChoice.self, from: d) else { return }
        modellWaehlen(w)
    }
    private func modellWaehlen(_ w: ModelChoice) {
        let vorher = ClaudeVerbindung.wahl
        ModelChoice.current = w
        einstellungen.modell.auffrischenWahl()
        guard w != vorher else { return }
        neuStarten()
        protokoll.schreiben(["art": "modell", "modell": w.model, "name": w.fullName, "anbieter": w.provider.rawValue])
    }
    private func stufeWaehlen(_ s: String) {
        guard s != ModelChoice.effort else { return }
        ModelChoice.effort = s
        neuStarten()
        protokoll.schreiben(["art": "denkstufe", "stufe": s])
    }
    private func neuStarten() {
        claude.neueRunde()
        lupe.beenden(); lupe.starten()
    }
    @objc private func menueAusblenden() { ausblendenUmschalten(weg: "menü") }
    @objc private func menueEinstellungen() { einstellungen.zeigen() }
    @objc private func menueStift() {
        Self.stiftAn.toggle()
        if !Self.stiftAn { stiftWegraeumen() }
        protokoll.schreiben(["art": "stift_schalter", "an": Self.stiftAn])
    }
    @objc private func menueFreigabe(_ sender: NSMenuItem) {
        guard let kennung = sender.representedObject as? String else { return }
        let an = !Sehen.darfHinsehen(kennung)
        Sehen.freigeben(kennung, an)
        if an, let app = vorneApp { Sehen.weckeAuf(app) }
        protokoll.schreiben(["art": "freigabe_app", "app": kennung, "an": an])
        if let app = vorneApp, app.bundleIdentifier == kennung { begleitungProgramm(app) }
    }
    @objc private func menueProtokoll() { NSWorkspace.shared.activateFileViewerSelecting([AppOrdner.protokoll]) }
    @objc private func menueBeenden() { NSApp.terminate(nil) }
}
