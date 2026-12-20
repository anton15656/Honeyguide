import Foundation

@MainActor
final class Begleitlauf {
    let ziel: String
    let begleiter: Begleiter
    let gespraech: Begleitgespraech
    let fuehrung: Markenfuehrung
    let journal: Journal?
    var beiMeldung: ((Begleiter.Meldung) -> Void)?
    private(set) var fremd: String?
    private(set) var beendet = false
    private(set) var karten = 0
    private var karteNr: Int?
    private var gescrolltAuf: Int?

    init(ziel: String, quelle: Begleitquelle, modell: Begleitfrager, journal: Journal?, flaeche: Markenflaeche) {
        self.ziel = ziel
        self.journal = journal
        begleiter = Begleiter(ziel: ziel, quelle: quelle, modell: modell, journal: journal)
        gespraech = Begleitgespraech(begleiter)
        fuehrung = Markenfuehrung(flaeche)
        begleiter.beiMeldung = { [weak self] m in
            guard let self else { return }
            if case .marke(let nr, _, _, _, _, _) = m {
                self.karten += 1
                self.karteNr = nr
            }
            self.fuehrung.meldung(m)
            self.beiMeldung?(m)
        }
    }

    func laufen() async -> Begleiter.Ende {
        let ende = await begleiter.laufen()
        beendet = true
        return ende
    }

    func feldAuf() {
        guard !beendet else { return }
        gespraech.feldAuf()
        zeileAnpassen()
    }

    func senden(_ text: String) -> Begleitgespraech.Folge {
        let f = gespraech.senden(text)
        zeileAnpassen()
        return f
    }

    func knopf(_ satz: Begleitsatz) -> Begleitgespraech.Folge { senden(satz.rawValue) }

    func schliessen() {
        if gespraech.fensterOffen { gespraech.fensterZu() }
        if gespraech.feldOffen { gespraech.feldZu() }
        zeileAnpassen()
    }

    func programm(_ name: String, erlaubt: Bool) {
        guard !beendet else { return }
        if erlaubt {
            guard fremd != nil else { return }
            fremd = nil
            journal?.schreiben(["art": "programm", "name": name, "freigegeben": true])
            begleiter.loesen(.programm)
        } else {
            guard fremd != name else { return }
            fremd = name
            journal?.schreiben(["art": "programm", "name": name, "freigegeben": false])
            zeileAnpassen()
            begleiter.anhalten(.programm)
        }
        zeileAnpassen()
    }

    private func zeileAnpassen() {
        let zeile: String
        if let fremd { zeile = Self.nichtHin(fremd) }
        else if begleiter.halt == [.pause] { zeile = Self.pausiertAllein }
        else { zeile = Markenfuehrung.pausiert }
        fuehrung.pausenZeileSetzen(zeile)
    }

    static var pausiertAllein: String { L("%@ · go on: %@, then “Next”", Markenfuehrung.pausiert, Einstellungen.kuerzel(.rufen).inWorten) }

    func beenden(weg: String) {
        guard !beendet else { return }
        journal?.schreiben(["art": "beendet", "weg": weg])
        begleiter.abbrechen()
    }

    func eingabe(_ e: Eingabe) {
        if fuehrung.aufKarte(e) {
            guard !beendet, e.art != .scroll || gescrolltAuf != karteNr else { return }
            if e.art == .scroll { gescrolltAuf = karteNr }
            journal?.schreiben(["art": "auf_karte", "eingabe": e.art.rawValue, "karte": karteNr ?? NSNull()])
            return
        }
        begleiter.eingabe(e)
        fuehrung.eingabe(e)
    }

    func kopiert() {
        guard !beendet else { return }
        journal?.schreiben(["art": "kopiert", "karte": karteNr ?? NSNull()])
    }

    static func nichtHin(_ name: String) -> String { L("I don't look into “%@” · allow: %@", name, Einstellungen.kuerzel(.rufen).inWorten) }
}
