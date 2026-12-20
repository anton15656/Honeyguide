import AppKit

struct DoppelTipp {
    let taste: Tastenkuerzel.Sondertaste
    static let maxTippDauer: TimeInterval = 0.35
    static let maxPause: TimeInterval = 0.40

    private var zustand = Zustand.ruhe

    private enum Zustand {
        case ruhe
        case ersterDruck(TimeInterval)
        case ersterTippVorbei(TimeInterval)
        case zweiterDruck(TimeInterval)
    }

    init(_ taste: Tastenkuerzel.Sondertaste) { self.taste = taste }

    mutating func verarbeite(sonderwechsel: Bool, code: UInt16, sonder: NSEvent.ModifierFlags, zeit: TimeInterval) -> Bool {
        guard sonderwechsel else { zustand = .ruhe; return false }
        let tasten = sonder.intersection(.deviceIndependentFlagsMask)
        let andere = tasten.intersection(Tastenkuerzel.sonderMaske.union(.function).subtracting(taste.flagge))
        guard taste.codes.contains(code), andere.isEmpty else { zustand = .ruhe; return false }
        let gedrueckt = tasten.contains(taste.flagge)

        switch (zustand, gedrueckt) {
        case (.ersterDruck(let seit), false):
            zustand = zeit - seit <= Self.maxTippDauer ? .ersterTippVorbei(zeit) : .ruhe
        case (.ersterTippVorbei(let seit), true):
            zustand = zeit - seit <= Self.maxPause ? .zweiterDruck(zeit) : .ersterDruck(zeit)
        case (.zweiterDruck(let seit), false):
            zustand = .ruhe
            return zeit - seit <= Self.maxTippDauer
        case (_, true):
            zustand = .ersterDruck(zeit)
        case (_, false):
            zustand = .ruhe
        }
        return false
    }
}

struct ZusammenTipp {
    let tasten: NSEvent.ModifierFlags
    static let maxGriff: TimeInterval = 0.5
    static let maxHalten: TimeInterval = 0.5

    private enum Zustand {
        case ruhe
        case sammeln(beginn: TimeInterval)
        case alle(beginn: TimeInterval, seit: TimeInterval)
        case gestoert
    }
    private var zustand = Zustand.ruhe

    init(_ tasten: NSEvent.ModifierFlags) { self.tasten = tasten.intersection(Tastenkuerzel.sonderMaske) }

    mutating func stoeren() {
        if case .ruhe = zustand { return }
        zustand = .gestoert
    }

    mutating func verarbeite(sonderwechsel: Bool, sonder: NSEvent.ModifierFlags, zeit: TimeInterval) -> TimeInterval? {
        let gehalten = sonder.intersection(Tastenkuerzel.sonderMaske.union(.function))
        guard sonderwechsel else {
            zustand = gehalten.isEmpty ? .ruhe : .gestoert
            return nil
        }
        let nurMeine = gehalten.subtracting(tasten).isEmpty
        switch zustand {
        case .ruhe:
            guard !gehalten.isEmpty else { return nil }
            zustand = !nurMeine ? .gestoert : gehalten == tasten ? .alle(beginn: zeit, seit: zeit) : .sammeln(beginn: zeit)
        case .sammeln(let beginn):
            if gehalten.isEmpty {
                zustand = .ruhe
            } else if !nurMeine || zeit - beginn > Self.maxGriff {
                zustand = .gestoert
            } else if gehalten == tasten {
                zustand = .alle(beginn: beginn, seit: zeit)
            }
        case .alle(let beginn, let seit):
            if gehalten == tasten { return nil }
            zustand = gehalten.isEmpty ? .ruhe : .gestoert
            if nurMeine, zeit - seit <= Self.maxHalten { return zeit - beginn }
        case .gestoert:
            if gehalten.isEmpty { zustand = .ruhe }
        }
        return nil
    }
}

struct KuerzelAufnahme {
    enum Ergebnis: Equatable {
        case weiter
        case genommen(Tastenkuerzel)
        case meldung(String)
        case abbrechen
        case einmal(Tastenkuerzel.Sondertaste)
    }
    static var hinweis: String { L("Tap a modifier key twice, hold two together like ⌃⌥, or add a key like ⌥⌘K.") }

    private(set) var gehalten: NSEvent.ModifierFlags = []
    private var hoechst: NSEvent.ModifierFlags = []
    private var tasteDabei = false
    private var tipps = Tastenkuerzel.Sondertaste.allCases.map(DoppelTipp.init)
    private var nummer = 0

    var ereignisse: Int { nummer }

    mutating func taste(code: UInt16, sonder alle: NSEvent.ModifierFlags) -> Ergebnis {
        nummer += 1
        let sonder = alle.intersection(Tastenkuerzel.sonderMaske)
        if code == 53, sonder.isEmpty { return .abbrechen }
        tasteDabei = true
        for i in tipps.indices { _ = tipps[i].verarbeite(sonderwechsel: false, code: code, sonder: alle, zeit: 0) }
        let k = Tastenkuerzel.kombination(taste: code, sonder: sonder.rawValue)
        return k.erlaubt ? .genommen(k) : .meldung(L("A key alone or with only ⇧ doesn't work.") + " " + Self.hinweis)
    }

    mutating func sonderwechsel(code: UInt16, sonder alle: NSEvent.ModifierFlags, zeit: TimeInterval) -> Ergebnis {
        nummer += 1
        gehalten = alle.intersection(Tastenkuerzel.sonderMaske)
        hoechst.formUnion(gehalten)
        var doppel: Tastenkuerzel.Sondertaste?
        for i in tipps.indices where tipps[i].verarbeite(sonderwechsel: true, code: code, sonder: alle, zeit: zeit) { doppel = tipps[i].taste }
        guard gehalten.isEmpty else { return .weiter }
        let h = hoechst, dabei = tasteDabei
        hoechst = []
        tasteDabei = false
        if let doppel { return .genommen(.doppel(doppel)) }
        guard !dabei else { return .weiter }
        let tasten = Tastenkuerzel.sondertasten(h)
        if tasten.count >= 2 { return .genommen(.zusammen(sonder: h.rawValue)) }
        if let t = tasten.first { return .einmal(t) }
        return .weiter
    }

    func nurEinmal(seit nummerDamals: Int) -> Bool { nummer == nummerDamals }
}
