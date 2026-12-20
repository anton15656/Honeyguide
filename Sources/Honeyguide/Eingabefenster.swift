import AppKit
import SwiftUI

@MainActor
final class Eingabefenster: Ebene, NSTextFieldDelegate {
    var beimAbschicken: ((String) -> Void)?
    var beimSchliessen: (() -> Void)?
    var beimBegleiten: ((String) -> Void)?
    var beimSatz: ((Begleitsatz) -> Void)?
    var beimErlauben: (() -> Void)?
    var beimVorbild: (() -> Void)?
    private(set) var vorbild: (jpeg: Data, name: String)?
    private let vorbildZeile = NSStackView()
    private let vorbildText = NSTextField(labelWithString: "")
    private let vorbildEntfernen = NSButton(title: L("Remove"), target: nil, action: nil)
    private let vorbildKnopf = NSButton(title: L("Reference image …"), target: nil, action: nil)
    private lazy var editor: Feldeditor = {
        let e = Feldeditor()
        e.isFieldEditor = true
        e.beimBild = { [weak self] ablage in self?.bildNehmen(ablage) ?? false }
        return e
    }()

    private let eingabe = NSTextField()
    private let modell = ErklaerModell()
    private lazy var erklaerung = NSHostingView(rootView: ErklaerAnsicht(modell: modell))
    private let statuszeile = NSTextField(labelWithString: "")
    private let stapel = NSStackView()
    private var antwortHoehe: NSLayoutConstraint?

    private let startZeile = NSStackView()
    private let startKnopf = NSButton(title: L("Guide me  ⌘↩"), target: nil, action: nil)
    private let freigabeZeile = NSStackView()
    private let freigabeText = NSTextField(wrappingLabelWithString: "")
    private let freigabeKnopf = NSButton(title: L("Allow"), target: nil, action: nil)
    private let satzZeilen = NSStackView()
    private var satzKnoepfe: [Begleitsatz: NSButton] = [:]
    private(set) var begleitet = false
    private var meideRing: [NSRect] = []
    private var meideKarte: [NSRect] = []

    private var breiteTeile: [NSLayoutConstraint] = []
    private var breite: CGFloat = 480
    private let rand: CGFloat = 10
    private let ecke: CGFloat = 6
    private var innenBreite: CGFloat { breite - 2 * rand }
    private let positionSchluessel = "feldObenLinks"
    private var schutz: [CGRect] = []
    private let toenung = NSView()
    private var ziehenVon: NSPoint?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 460, height: 60),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.overlayWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        appearance = Aussehen.appearance
        aufbauen()
        modell.beimBlaettern = { [weak self] richtung in self?.beimBlaettern?(richtung) }
        modell.beimWaehlen = { [weak self] schritt in
            self?.modell.alle = false
            self?.fuehrungLaeuft = true
            self?.beimWaehlen?(schritt)
            self?.breiteAnpassen()
        }
        modell.beimUmschalten = { [weak self] in
            guard let self else { return }
            self.modell.alle.toggle()
            self.fuehrungLaeuft = !self.modell.alle
            self.breiteAnpassen()
        }
        modell.beiHoehe = { [weak self] hoehe in self?.hoeheGemeldet(hoehe) }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown && event.keyCode == 53 {
            beimSchliessen?()
            return
        }
        if event.type == .keyDown, event.keyCode == 36 || event.keyCode == 76, event.modifierFlags.contains(.command) {
            if begleitet { beimAbschicken?(eingabe.stringValue) } else { beimBegleiten?(eingabe.stringValue) }
            return
        }
        if event.type == .keyDown, let befehl = Self.bearbeiten(event) {
            if befehl == #selector(NSText.paste(_:)), Vorbild.hatBild(NSPasteboard.general, auchMitText: false) {
                _ = bildNehmen(NSPasteboard.general)
                return
            }
            if befehl == #selector(NSText.paste(_:)), eingabe.currentEditor() == nil {
                makeFirstResponder(eingabe)
                eingabe.currentEditor()?.selectedRange = NSRange(location: (eingabe.stringValue as NSString).length, length: 0)
            }
            if firstResponder?.tryToPerform(befehl, with: self) != true { super.sendEvent(event) }
            if befehl == #selector(NSText.copy(_:)) || befehl == #selector(NSText.cut(_:)) {
                DispatchQueue.main.async { Erklaerung.zwischenablageReinigen() }
            }
            if befehl == #selector(NSText.paste(_:)) || befehl == #selector(NSText.cut(_:)) { knoepfeAnpassen() }
            return
        }
        if event.type == .leftMouseDown { ziehenVon = frame.origin }
        if event.type == .leftMouseUp {
            super.sendEvent(event)
            if let von = ziehenVon, von != frame.origin { positionMerken() }
            ziehenVon = nil
            return
        }
        if event.type == .keyDown, fuehrungLaeuft, event.keyCode == 125 || event.keyCode == 126 {
            beimBlaettern?(event.keyCode == 125 ? 1 : -1)
            return
        }
        super.sendEvent(event)
    }

    nonisolated static func bearbeiten(_ e: NSEvent) -> Selector? {
        let tasten = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard tasten.contains(.command), !tasten.contains(.control), !tasten.contains(.option) else { return nil }
        switch e.charactersIgnoringModifiers?.lowercased() {
        case "x": return #selector(NSText.cut(_:))
        case "c": return #selector(NSText.copy(_:))
        case "v": return #selector(NSText.paste(_:))
        case "a": return #selector(NSText.selectAll(_:))
        case "z": return tasten.contains(.shift) ? Selector(("redo:")) : Selector(("undo:"))
        default: return nil
        }
    }

    var beimBlaettern: ((Int) -> Void)?
    var beimWaehlen: ((Int) -> Void)?
    private var fuehrungLaeuft = false

    func zeigeSchritte(_ schritte: [FuehrungsSchritt], aktuell: Int, schreibtNoch: Bool, alle: Bool? = nil, wartet: Bool = false) {
        if let alle { modell.alle = alle }
        fuehrungLaeuft = !modell.alle
        modell.nummeriert = true
        modell.karten = schritte.enumerated().map { Erklaerung.karte(aus: $0.element, nummer: $0.offset, amEnde: !schreibtNoch || $0.offset < schritte.count - 1) }
        modell.aktuell = min(max(aktuell, 0), max(modell.karten.count - 1, 0))
        modell.schreibtNoch = schreibtNoch
        modell.wartetAufNaechsten = wartet
        erklaerung.isHidden = modell.karten.isEmpty
        breiteAnpassen()
    }

    func schritteAusserhalb(_ an: Bool) {
        fuehrungLaeuft = an
        if an {
            modell.karten = []
            modell.inhaltHoehe = 0
            erklaerung.isHidden = true
            breiteAnpassen()
        }
    }

    func farbenAuffrischen() {
        appearance = Aussehen.appearance
        let p = Aussehen.palette
        feldFarben(p)
        statuszeile.textColor = p.text2
        vorbildText.textColor = p.text2
        freigabeText.textColor = p.text2
    }

    func begleitungZeigen(_ laeuft: Bool) {
        begleitet = laeuft
        eingabe.placeholderString = laeuft ? L("Ask me something, or say what's different …") : L("Ask me something …")
        if !laeuft { meideRing = []; meideKarte = [] }
        knoepfeAnpassen()
    }

    func freigabeFragen(_ programm: String?, start: Bool = false) {
        if let programm {
            freigabeText.stringValue = L("You excluded “%@”, so Honeyguide doesn't look into it. Allow? (Pictures go to %@)", programm, ClaudeVerbindung.anbieter)
            freigabeKnopf.title = start ? L("Allow and guide") : L("Allow")
        }
        freigabeZeile.isHidden = programm == nil
        groesseAnpassen()
    }

    func meide(ring: [CGRect], karte: CGRect?) {
        let hauptHoehe = NSScreen.screens.first?.frame.height ?? 0
        func mac(_ r: CGRect, _ rand: CGFloat) -> NSRect {
            NSRect(x: r.minX, y: hauptHoehe - r.maxY, width: r.width, height: r.height).insetBy(dx: -rand, dy: -rand)
        }
        meideRing = ring.map { mac($0, 8) }
        meideKarte = karte.map { [mac($0, 6)] } ?? []
        groesseAnpassen()
    }

    func knopf(_ satz: Begleitsatz) -> NSButton? { satzKnoepfe[satz] }

    private func knoepfeAnpassen() {
        let leer = eingabe.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        startZeile.isHidden = begleitet || leer
        satzZeilen.isHidden = !begleitet
        groesseAnpassen()
    }

    func controlTextDidChange(_ obj: Notification) {
        let leer = eingabe.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if startZeile.isHidden != (begleitet || leer) { knoepfeAnpassen() }
    }

    @objc private func startGeklickt() { beimBegleiten?(eingabe.stringValue) }
    @objc private func satzGeklickt(_ sender: NSButton) {
        guard let satz = satzKnoepfe.first(where: { $0.value === sender })?.key else { return }
        beimSatz?(satz)
    }
    @objc private func erlaubenGeklickt() { beimErlauben?() }

    override func fieldEditor(_ createFlag: Bool, for object: Any?) -> NSText? {
        (object as? NSTextField) === eingabe ? editor : super.fieldEditor(createFlag, for: object)
    }

    func vorbildSetzen(_ neu: (jpeg: Data, name: String)?, melden: Bool = false) {
        vorbild = neu
        vorbildText.stringValue = neu.map { L("Reference: %@", $0.name) } ?? ""
        vorbildZeile.isHidden = neu == nil
        groesseAnpassen()
        if melden { beimVorbild?() }
    }

    private func bildNehmen(_ ablage: NSPasteboard) -> Bool {
        guard let neu = Vorbild.lesen(ablage) else {
            status(L("I couldn't read this image."))
            return false
        }
        vorbildSetzen(neu, melden: true)
        return true
    }

    @objc private func vorbildEntfernenGeklickt() { vorbildSetzen(nil, melden: true) }

    @objc private func vorbildWaehlenGeklickt() {
        let auswahl = NSOpenPanel()
        auswahl.allowedContentTypes = [.image]
        auswahl.allowsMultipleSelection = false
        auswahl.message = L("A picture of what the result should look like")
        auswahl.level = NSWindow.Level(rawValue: level.rawValue + 1)
        NSApp.activate()
        auswahl.begin { [weak self] antwort in
            guard antwort == .OK, let url = auswahl.url, let self else { return }
            guard let neu = Vorbild.laden(url) else { self.status(L("I couldn't read this image.")); return }
            self.vorbildSetzen(neu, melden: true)
            self.makeKeyAndOrderFront(nil)
        }
    }

    private static func knopfStil(_ k: NSButton) {
        k.bezelStyle = .rounded
        k.controlSize = .small
        k.font = Aussehen.schrift(.hinweis)
        k.refusesFirstResponder = true
        k.setContentHuggingPriority(.required, for: .horizontal)
    }

    func zeigen() {
        if klapptEin { zurueckGerufen = true }
        farbenAuffrischen()
        if !isVisible {
            schutz = []
            positionieren()
            if !meideRing.isEmpty || !meideKarte.isEmpty { groesseAnpassen() }
        }
        makeKeyAndOrderFront(nil)
        makeFirstResponder(eingabe)
        eingabe.currentEditor()?.selectAll(nil)
    }

    var eingabeText: String { eingabe.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }

    private(set) var klapptEin = false
    private var zurueckGerufen = false

    func einklappen(zu ziel: NSRect, fertig: @escaping @MainActor () -> Void) {
        guard isVisible, !klapptEin else { fertig(); return }
        klapptEin = true
        let start = frame
        NSAnimationContext.runAnimationGroup({ k in
            k.duration = Aussehen.bewegungReduzieren ? 0.15 : 0.24
            k.timingFunction = CAMediaTimingFunction(name: .easeIn)
            if !Aussehen.bewegungReduzieren {
                let klein = NSRect(x: ziel.minX, y: ziel.midY - min(start.height, 40) / 2, width: min(start.width, 120), height: min(start.height, 40))
                animator().setFrame(klein, display: true)
            }
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let zurueck = self.zurueckGerufen
                self.zurueckGerufen = false
                if !zurueck { self.orderOut(nil) }
                self.setFrame(start, display: false)
                self.alphaValue = 1
                self.klapptEin = false
                if zurueck { self.groesseAnpassen() } else { fertig() }
            }
        })
    }

    func antwortBeginnt() {
        zeigeAntwort("")
        status(L("looking …"))
    }

    func zeigeAntwort(_ text: String) {
        fuehrungLaeuft = false
        modell.alle = false
        modell.nummeriert = false
        modell.aktuell = 0
        modell.schreibtNoch = false
        modell.wartetAufNaechsten = false
        modell.karten = text.isEmpty ? [] : [Erklaerung.karte(aus: FuehrungsSchritt(striche: [], text: text, geschlossen: true), nummer: 0, amEnde: true)]
        if text.isEmpty { modell.inhaltHoehe = 0 }
        erklaerung.isHidden = text.isEmpty
        breiteAnpassen()
    }

    func masse() -> String {
        "Feld \(Int(frame.width))×\(Int(frame.height)) · Erklärung \(Int(erklaerung.frame.width))×\(Int(erklaerung.frame.height)) · Inhalt \(Int(modell.inhaltHoehe)) hoch · Grenze \(Int(modell.hoeheGrenze))"
    }

    func status(_ text: String) {
        statuszeile.stringValue = text
        statuszeile.isHidden = text.isEmpty
        groesseAnpassen()
    }

    func schuetze(_ stellen: [CGRect]) {
        let hauptHoehe = NSScreen.screens.first?.frame.height ?? 0
        schutz = stellen.map { NSRect(x: $0.minX, y: hauptHoehe - $0.maxY, width: $0.width, height: $0.height).insetBy(dx: -14, dy: -10) }
        groesseAnpassen()
    }

    private func aufbauen() {
        let hintergrund = Ablagehintergrund()
        hintergrund.beimBild = { [weak self] ablage in self?.bildNehmen(ablage) ?? false }
        hintergrund.registerForDraggedTypes([.fileURL, .tiff, .png])
        hintergrund.material = .popover
        hintergrund.blendingMode = .behindWindow
        hintergrund.state = .active
        hintergrund.maskImage = Self.abgerundet(radius: ecke)
        contentView = hintergrund
        toenung.wantsLayer = true
        toenung.layer?.cornerRadius = ecke
        toenung.layer?.cornerCurve = .continuous
        feldFarben(Aussehen.palette)
        toenung.translatesAutoresizingMaskIntoConstraints = false
        hintergrund.addSubview(toenung)

        eingabe.placeholderString = L("Ask me something …")
        eingabe.font = Aussehen.schrift(.text)
        eingabe.isBordered = false
        eingabe.isBezeled = false
        eingabe.drawsBackground = false
        eingabe.focusRingType = .none
        eingabe.usesSingleLineMode = true
        eingabe.lineBreakMode = .byTruncatingHead
        eingabe.delegate = self

        erklaerung.sizingOptions = []
        erklaerung.isHidden = true

        statuszeile.font = Aussehen.schrift(.klein)
        statuszeile.textColor = Aussehen.palette.text2
        statuszeile.lineBreakMode = .byTruncatingTail
        statuszeile.isHidden = true

        startKnopf.target = self
        startKnopf.action = #selector(startGeklickt)
        Self.knopfStil(startKnopf)
        startZeile.orientation = .horizontal
        startZeile.addArrangedSubview(startKnopf)
        vorbildKnopf.target = self
        vorbildKnopf.action = #selector(vorbildWaehlenGeklickt)
        Self.knopfStil(vorbildKnopf)
        startZeile.addArrangedSubview(vorbildKnopf)
        vorbildText.font = Aussehen.schrift(.hinweis)
        vorbildText.textColor = Aussehen.palette.text2
        vorbildText.lineBreakMode = .byTruncatingMiddle
        vorbildEntfernen.target = self
        vorbildEntfernen.action = #selector(vorbildEntfernenGeklickt)
        Self.knopfStil(vorbildEntfernen)
        vorbildZeile.orientation = .horizontal
        vorbildZeile.spacing = 8
        vorbildZeile.addArrangedSubview(vorbildText)
        vorbildZeile.addArrangedSubview(vorbildEntfernen)
        vorbildZeile.isHidden = true
        startZeile.isHidden = true
        freigabeText.font = Aussehen.schrift(.hinweis)
        freigabeText.textColor = Aussehen.palette.text2
        freigabeKnopf.target = self
        freigabeKnopf.action = #selector(erlaubenGeklickt)
        Self.knopfStil(freigabeKnopf)
        freigabeZeile.orientation = .vertical
        freigabeZeile.alignment = .leading
        freigabeZeile.spacing = 6
        freigabeZeile.addArrangedSubview(freigabeText)
        freigabeZeile.addArrangedSubview(freigabeKnopf)
        freigabeZeile.isHidden = true
        satzZeilen.orientation = .vertical
        satzZeilen.alignment = .leading
        satzZeilen.spacing = 6
        for reihe: [Begleitsatz] in [[.weiter, .pause, .beenden], [.selbstGemacht, .ueberspringen, .findeNicht]] {
            let zeile = NSStackView()
            zeile.orientation = .horizontal
            zeile.spacing = 6
            for satz in reihe {
                let k = NSButton(title: satz.titel, target: self, action: #selector(satzGeklickt(_:)))
                Self.knopfStil(k)
                satzKnoepfe[satz] = k
                zeile.addArrangedSubview(k)
            }
            satzZeilen.addArrangedSubview(zeile)
        }
        satzZeilen.isHidden = true

        for ansicht in [eingabe, vorbildZeile, startZeile, freigabeZeile, satzZeilen, erklaerung, statuszeile] as [NSView] { stapel.addArrangedSubview(ansicht) }
        stapel.orientation = .vertical
        stapel.alignment = .leading
        stapel.spacing = 10
        stapel.edgeInsets = NSEdgeInsets(top: rand, left: rand, bottom: rand, right: rand)
        stapel.translatesAutoresizingMaskIntoConstraints = false
        hintergrund.addSubview(stapel)

        let hoehe = erklaerung.heightAnchor.constraint(equalToConstant: 0)
        antwortHoehe = hoehe
        breiteTeile = [eingabe, erklaerung, statuszeile, freigabeText].map { $0.widthAnchor.constraint(equalToConstant: innenBreite) }
        NSLayoutConstraint.activate(breiteTeile + [
            toenung.topAnchor.constraint(equalTo: hintergrund.topAnchor),
            toenung.bottomAnchor.constraint(equalTo: hintergrund.bottomAnchor),
            toenung.leadingAnchor.constraint(equalTo: hintergrund.leadingAnchor),
            toenung.trailingAnchor.constraint(equalTo: hintergrund.trailingAnchor),
            stapel.topAnchor.constraint(equalTo: hintergrund.topAnchor),
            stapel.leadingAnchor.constraint(equalTo: hintergrund.leadingAnchor),
            stapel.trailingAnchor.constraint(equalTo: hintergrund.trailingAnchor),
            hoehe,
        ])
    }

    private func breiteAnpassen() {
        let sicht = (screen ?? NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let grenze = min(720, sicht.width * 0.62)
        let neu = modell.sichtbar.map { Erklaerung.wunschBreite($0, grenze: grenze) }.max() ?? 480
        breite = neu
        modell.breite = neu
        breiteTeile.forEach { $0.constant = innenBreite }
        modell.hoeheGrenze = sicht.height - 96
        groesseAnpassen()
    }

    private func hoeheGemeldet(_ hoehe: CGFloat) {
        guard !erklaerung.isHidden else { return }
        let neu = ceil(hoehe)
        guard abs((antwortHoehe?.constant ?? 0) - neu) > 0.5 else { return }
        antwortHoehe?.constant = neu
        groesseAnpassen()
    }

    private func groesseAnpassen() {
        guard !klapptEin else { return }
        if erklaerung.isHidden { antwortHoehe?.constant = 0 }
        stapel.layoutSubtreeIfNeeded()
        let hoehe = ceil(stapel.fittingSize.height)
        let schirm = screen ?? NSScreen.main ?? NSScreen.screens[0]
        let sicht = schirm.visibleFrame
        var f = frame
        let klebtRechts = sicht.maxX - f.maxX < 60
        let alteRechte = f.maxX
        f.origin.y = f.maxY - hoehe
        f.size = NSSize(width: breite, height: hoehe)
        if klebtRechts { f.origin.x = alteRechte - breite }
        f = Self.aufSchirm(f, sicht)
        if meideRing.isEmpty, meideKarte.isEmpty {
            if schutz.contains(where: { f.intersects($0) }) { f = Self.ausweichen(f, vor: schutz, in: sicht) }
        } else {
            f = Self.platz(fuer: f, in: sicht, hart: schutz + meideRing, weich: meideKarte)
        }
        guard f != frame else { return }
        if isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { kontext in
                kontext.duration = 0.16
                kontext.timingFunction = CAMediaTimingFunction(name: .easeOut)
                animator().setFrame(f, display: true)
            }
        } else {
            setFrame(f, display: true)
        }
        invalidateShadow()
    }

    nonisolated private static func aufSchirm(_ r: NSRect, _ sicht: NSRect) -> NSRect {
        var f = r
        f.origin.x = min(max(f.minX, sicht.minX + 8), sicht.maxX - f.width - 8)
        f.origin.y = max(min(f.minY, sicht.maxY - f.height - 8), sicht.minY + 8)
        return f
    }

    nonisolated static func ausweichen(_ f: NSRect, vor stellen: [NSRect], in sicht: NSRect) -> NSRect {
        var lagen: [NSRect] = []
        for s in stellen {
            for ursprung in [NSPoint(x: s.maxX, y: f.minY), NSPoint(x: s.minX - f.width, y: f.minY),
                             NSPoint(x: f.minX, y: s.maxY), NSPoint(x: f.minX, y: s.minY - f.height)] {
                lagen.append(aufSchirm(NSRect(origin: ursprung, size: f.size), sicht))
            }
        }
        func deckung(_ r: NSRect) -> CGFloat {
            stellen.reduce(0) { summe, s in
                let d = r.intersection(s)
                return summe + (d.isNull ? 0 : d.width * d.height)
            }
        }
        func weg(_ r: NSRect) -> CGFloat { hypot(r.minX - f.minX, r.minY - f.minY) }
        return lagen.min { (deckung($0), weg($0)) < (deckung($1), weg($1)) } ?? f
    }

    nonisolated static func platz(fuer f: NSRect, in sicht: NSRect, hart: [NSRect], weich: [NSRect]) -> NSRect {
        func ueberdeckt(_ r: NSRect, _ liste: [NSRect]) -> CGFloat {
            liste.reduce(0) { summe, h in
                let b = min(r.maxX, h.maxX) - max(r.minX, h.minX), hh = min(r.maxY, h.maxY) - max(r.minY, h.minY)
                return summe + (b > 0 && hh > 0 ? b * hh : 0)
            }
        }
        if ueberdeckt(f, hart) == 0, ueberdeckt(f, weich) == 0 { return f }
        let w = f.width, h = f.height
        let xMin = sicht.minX + 8, xMax = max(xMin, sicht.maxX - w - 8), yMin = sicht.minY + 8, yMax = max(yMin, sicht.maxY - h - 8)
        let alle = hart + weich
        let xs = ([f.minX, xMin, xMax] + alle.flatMap { [$0.maxX, $0.minX - w] }).filter { $0 >= xMin && $0 <= xMax }
        let ys = ([f.minY, yMin, yMax] + alle.flatMap { [$0.maxY, $0.minY - h] }).filter { $0 >= yMin && $0 <= yMax }
        var beste = f
        var wert = (CGFloat.infinity, CGFloat.infinity, CGFloat.infinity)
        for x in xs {
            for y in ys {
                let r = NSRect(x: x, y: y, width: w, height: h)
                let v = (ueberdeckt(r, hart), ueberdeckt(r, weich), hypot(x - f.minX, y - f.minY))
                if v < wert { wert = v; beste = r }
            }
        }
        return beste
    }

    private func positionieren() {
        groesseAnpassen()
        if let gemerkt = UserDefaults.standard.string(forKey: positionSchluessel).map(NSPointFromString),
           NSScreen.screens.contains(where: { $0.visibleFrame.insetBy(dx: -1, dy: -1).contains(gemerkt) }) {
            setFrameTopLeftPoint(gemerkt)
            return
        }
        let maus = NSEvent.mouseLocation
        let schirm = NSScreen.screens.first { NSMouseInRect(maus, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        let sicht = schirm.visibleFrame
        setFrameTopLeftPoint(NSPoint(x: sicht.maxX - frame.width - 20, y: sicht.maxY - 12))
    }

    private func positionMerken() {
        guard isVisible else { return }
        UserDefaults.standard.set(NSStringFromPoint(NSPoint(x: frame.minX, y: frame.maxY)), forKey: positionSchluessel)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            beimAbschicken?(eingabe.stringValue)
            return true
        }
        return false
    }

    private func feldFarben(_ p: Aussehen.Palette) {
        toenung.layer?.backgroundColor = p.feld.cgColor
        toenung.layer?.borderColor = p.feldRand.cgColor
        toenung.layer?.borderWidth = p.randBreite
    }

    private static func abgerundet(radius: CGFloat) -> NSImage {
        let ecke = ceil(radius * 1.6)
        let kante = ecke * 2 + 1
        let bild = NSImage(size: NSSize(width: kante, height: kante), flipped: false) { rechteck in
            NSColor.black.setFill()
            let form = RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rechteck).cgPath
            NSGraphicsContext.current?.cgContext.addPath(form)
            NSGraphicsContext.current?.cgContext.fillPath()
            return true
        }
        bild.capInsets = NSEdgeInsets(top: ecke, left: ecke, bottom: ecke, right: ecke)
        bild.resizingMode = .stretch
        return bild
    }
}
