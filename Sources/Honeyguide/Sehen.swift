import AppKit
import CoreText
import ApplicationServices
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers
import Vision

struct Stelle: Sendable {
    var nummer: String
    let art: String
    let name: String
    let rahmen: CGRect
}

struct Aufnahme: Sendable {
    var appName = ""
    var bundleID: String?
    var erlaubt = true
    var fensterTitel = ""
    var fensterRahmen = CGRect.zero
    var bildJPEG: Data?
    var voll: VollBild?
    var bildGroesse = CGSize.zero
    var elemente: [Stelle] = []
    var textzeilen: [Stelle] = []
    var rohText: [Stelle] = []
    var vscode: VSCodeLage?
    var dauer: [String: Int] = [:]
    var besuchteElemente = 0
    var hinweise: [String] = []

    func stelle(_ nummer: String) -> Stelle? {
        elemente.first { $0.nummer == nummer } ?? textzeilen.first { $0.nummer == nummer }
    }
}

struct VollBild: @unchecked Sendable { let bild: CGImage }

enum Sehen {
    private static let schluesselAusgenommen = "AusgenommeneApps"
    static func darfHinsehen(_ kennung: String?) -> Bool {
        guard let kennung else { return true }
        return !(UserDefaults.standard.stringArray(forKey: schluesselAusgenommen) ?? []).contains(kennung)
    }
    static func freigeben(_ kennung: String, _ an: Bool) {
        var liste = Set(UserDefaults.standard.stringArray(forKey: schluesselAusgenommen) ?? [])
        if an { liste.remove(kennung) } else { liste.insert(kennung) }
        UserDefaults.standard.set(Array(liste).sorted(), forKey: schluesselAusgenommen)
    }

    private static let maxElemente = 200
    private static let maxTextzeilen = 150
    private static let zeitFuerElemente: TimeInterval = 0.8
    private static let maxBildkante: CGFloat = 768
    private static let bildKanteOhneBruecke: CGFloat = 1366

    static func aufnehmen(pid: pid_t, appName: String, bundleID: String?, bruecke: Bruecke?, fensterTitel gesucht: String? = nil) async -> Aufnahme {
        let start = Date()
        var a = Aufnahme()
        a.appName = appName
        a.bundleID = bundleID
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.3)

        if let fenster = fokusFenster(pid: pid, titel: gesucht) {
            a.fensterTitel = fenster.titel
            a.fensterRahmen = fenster.rahmen
        } else {
            a.hinweise.append(L("no window via Accessibility"))
        }
        a.dauer["fenster"] = millisekunden(seit: start)

        let titel = a.fensterTitel
        let rahmen = a.fensterRahmen
        async let elementeTeil = elementeSammeln(pid: pid, fensterRahmen: rahmen, titel: gesucht)
        async let bildTeil = bildUndText(pid: pid, fensterRahmen: rahmen, titel: gesucht ?? titel)
        async let brueckenTeil = brueckeLesen(bruecke, fensterTitel: titel)
        let elemente = await elementeTeil
        let bild = await bildTeil
        let (lage, brueckeMs) = await brueckenTeil

        a.dauer["elemente"] = elemente.ms
        a.besuchteElemente = elemente.besucht
        if elemente.abgebrochen { a.hinweise.append(L("element list stopped after %ld ms", Int(elemente.ms))) }
        a.dauer["bild"] = bild.bildMs
        a.dauer["texterkennung"] = bild.textMs
        a.dauer["verkleinern"] = bild.verkleinernMs
        if bruecke != nil { a.dauer["bruecke"] = brueckeMs }
        if let hinweis = bild.hinweis { a.hinweise.append(hinweis) }
        if bruecke != nil && lage == nil { a.hinweise.append(L("VS Code bridge didn't answer")) }
        a.bildJPEG = bild.jpeg
        a.voll = bild.huelle.map { VollBild(bild: $0.bild) }
        if bundleID != "com.microsoft.VSCode", let voll = bild.huelle, let klein = fuerClaude(voll, kante: bildKanteOhneBruecke) {
            a.bildJPEG = klein.daten
            a.bildGroesse = klein.groesse
        }
        if a.bildGroesse == .zero { a.bildGroesse = bild.groesse }
        a.vscode = lage

        a.elemente = elemente.stellen.enumerated().map { i, s in
            var neu = s
            neu.nummer = "e\(i + 1)"
            return neu
        }
        a.rohText = bild.zeilen
        a.textzeilen = ohneDoppelte(bild.zeilen, elemente: a.elemente, lage: lage).filter { !istMuell($0.name) }
            .prefix(maxTextzeilen).enumerated().map { i, s in
                var neu = s
                neu.nummer = "t\(i + 1)"
                return neu
            }
        if a.elemente.isEmpty, bundleID != "com.microsoft.VSCode" { a.textzeilen = [] }
        a.dauer["gesamt"] = millisekunden(seit: start)
        return a
    }

    private static func ohneDoppelte(_ zeilen: [Stelle], elemente: [Stelle], lage: VSCodeLage?) -> [Stelle] {
        func schluessel(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let namen = elemente.map { schluessel($0.name) }
        var bruecke = (lage?.datei.map { Nachricht.fenster($0).map(\.text) } ?? []) + (lage?.probleme.map(\.text) ?? [])
        for befehl in lage?.terminal ?? [] { bruecke += [befehl.befehl] + befehl.ausgabe.components(separatedBy: "\n") }
        let brueckeZeilen = bruecke.map(schluessel).filter { $0.count > 3 }
        let brueckeGanz = brueckeZeilen.joined(separator: "|")
        return zeilen.filter { zeile in
            let s = schluessel(zeile.name)
            guard s.count >= 4, !brueckeGanz.contains(s), !namen.contains(where: { $0.contains(s) }) else { return false }
            return !brueckeZeilen.contains { aehnlich(s, $0) > 0.8 }
        }
    }

    static func istMuell(_ text: String) -> Bool {
        let zeichen = text.unicodeScalars.filter { $0 != " " }
        guard !zeichen.isEmpty else { return true }
        var anzahl: [Unicode.Scalar: Int] = [:]
        for z in zeichen { anzahl[z, default: 0] += 1 }
        return Double(anzahl.values.max() ?? 0) / Double(zeichen.count) >= 0.6
    }

    static func aehnlich(_ a: String, _ b: String) -> Double {
        func paare(_ s: String) -> [String: Int] {
            let z = Array(s)
            var p: [String: Int] = [:]
            if z.count > 1 { for i in 0..<(z.count - 1) { p[String(z[i...i + 1]), default: 0] += 1 } }
            return p
        }
        let pa = paare(a), pb = paare(b)
        let gemeinsam = pa.reduce(0) { $0 + min($1.value, pb[$1.key] ?? 0) }
        let alle = pa.values.reduce(0, +) + pb.values.reduce(0, +)
        return alle == 0 ? 0 : 2 * Double(gemeinsam) / Double(alle)
    }

    private static func brueckeLesen(_ bruecke: Bruecke?, fensterTitel: String) async -> (VSCodeLage?, Int) {
        guard let bruecke else { return (nil, 0) }
        let start = Date()
        let lage = await bruecke.lesen(fensterTitel: fensterTitel)
        return (lage, millisekunden(seit: start))
    }

    private struct ElementeErgebnis: Sendable {
        var stellen: [Stelle] = []
        var besucht = 0
        var ms = 0
        var abgebrochen = false
    }

    private static let grundAttribute = [kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
                                         kAXHelpAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute]
    private static let rollenMitWertAlsName: Set<String> = ["AXStaticText", "AXTextField", "AXComboBox", "AXPopUpButton"]
    private static let nurText: Set<String> = ["AXStaticText", "AXHeading", "AXOutline", "AXList"]
    nonisolated(unsafe) private static let kuerzel = try! Regex(#"\s*\((?:[^()]*[⌃⇧⌥⌘][^()]*|F\d+)\)|\s*\[⌥\].*$"#)
    private static let maxNamenslaenge = 45

    private static let behaelter: Set<String> = ["AXWindow", "AXWebArea", "AXScrollArea", "AXScrollBar", "AXValueIndicator",
                                                 "AXSplitter", "AXSplitGroup", "AXLayoutArea", "AXLayoutItem", "AXUnknown",
                                                 "AXApplication", "AXMenuBar", "AXToolbar", "AXTabGroup"]
    private static let bedienbar: Set<String> = ["AXButton", "AXMenuButton", "AXPopUpButton", "AXCheckBox", "AXRadioButton",
                                                 "AXTextField", "AXTextArea", "AXComboBox", "AXLink", "AXMenuBarItem",
                                                 "AXMenuItem", "AXRow", "AXCell", "AXDisclosureTriangle", "AXSlider", "AXIncrementor"]

    private static func elementeSammeln(pid: pid_t, fensterRahmen: CGRect, titel: String?) -> ElementeErgebnis {
        let start = Date()
        var e = ElementeErgebnis()
        let app = AXUIElementCreateApplication(pid)
        var gefunden: [(stelle: Stelle, bedienbar: Bool)] = []
        var gesehen = Set<String>()

        func merken(_ stelle: Stelle, bedienbar: Bool) {
            let r = stelle.rahmen
            let schluessel = "\(stelle.name)|\(Int(r.minX / 4))|\(Int(r.minY / 4))"
            guard !gesehen.contains(schluessel) else { return }
            if !stelle.name.isEmpty, gefunden.suffix(4).contains(where: { davor in
                davor.stelle.name.caseInsensitiveCompare(stelle.name) == .orderedSame && davor.stelle.rahmen.intersects(r)
            }) { return }
            gesehen.insert(schluessel)
            gefunden.append((stelle, bedienbar))
        }

        if let leiste = element(app, kAXMenuBarAttribute) {
            for menue in kinder(wert(leiste, kAXChildrenAttribute)).dropFirst() {
                if let name = text(wert(menue, kAXTitleAttribute)), let r = rahmen(menue) {
                    merken(Stelle(nummer: "", art: "MenuBarItem", name: name, rahmen: r), bedienbar: true)
                }
            }
        }

        guard let fenster = fensterElement(app, titel: titel) else {
            e.ms = millisekunden(seit: start)
            e.stellen = gefunden.map(\.stelle)
            return e
        }
        let attribute = grundAttribute as CFArray
        let fensterTitel = text(wert(fenster, kAXTitleAttribute)) ?? ""
        var gruppen = Set<String>()
        var stapel: [AXUIElement] = [fenster]
        while let el = stapel.popLast() {
            e.besucht += 1
            if Date().timeIntervalSince(start) > zeitFuerElemente || e.besucht > 8000 {
                e.abgebrochen = true
                break
            }
            var ergebnis: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(el, attribute, AXCopyMultipleAttributeOptions(rawValue: 0), &ergebnis) == .success,
                  let ergebnis else { continue }
            let werte = (ergebnis as NSArray).map { $0 as AnyObject }
            guard werte.count == grundAttribute.count else { continue }
            let rolle = text(werte[0]) ?? ""
            let unterrolle = text(werte[1])
            let r = rahmen(position: werte[5], groesse: werte[6])

            if let r, r.width >= 2, r.height >= 2 {
                if !r.intersects(fensterRahmen) { continue }
                if !behaelter.contains(rolle) && !nurText.contains(rolle) {
                    var name = text(werte[2]) ?? text(werte[3])
                    if name == nil, rollenMitWertAlsName.contains(rolle) { name = text(wert(el, kAXValueAttribute)) }
                    if name == nil { name = text(werte[4]) }
                    name = name.map { String($0.replacing(kuerzel, with: "").prefix(maxNamenslaenge)) }.flatMap { $0.isEmpty ? nil : $0 }
                    if rolle == "AXGroup", let n = name,
                       n.hasPrefix("~") || n.hasPrefix("/") || n.hasPrefix("file:") || n.contains("file:///") || n == fensterTitel
                        || !gruppen.insert(n.lowercased()).inserted {
                        name = nil
                    }
                    let istBedienbar = bedienbar.contains(rolle)
                    if let name {
                        merken(Stelle(nummer: "", art: kurzname(rolle, unterrolle), name: name, rahmen: r), bedienbar: istBedienbar)
                    } else if ["AXTextField", "AXTextArea", "AXComboBox"].contains(rolle) {
                        merken(Stelle(nummer: "", art: kurzname(rolle, unterrolle), name: "", rahmen: r), bedienbar: true)
                    }
                }
            }
            if rolle == "AXTextArea" { continue }
            stapel.append(contentsOf: kinder(werte[7]).reversed())
        }

        if gefunden.count > maxElemente {
            let platzFuerAndere = max(0, maxElemente - gefunden.filter(\.bedienbar).count)
            var andere = 0
            gefunden = gefunden.filter { eintrag in
                if eintrag.bedienbar { return true }
                andere += 1
                return andere <= platzFuerAndere
            }
            gefunden = Array(gefunden.prefix(maxElemente))
        }
        e.stellen = gefunden.map(\.stelle)
        e.ms = millisekunden(seit: start)
        return e
    }

    static func fensterElement(_ app: AXUIElement, titel: String?) -> AXUIElement? {
        guard let titel else { return element(app, kAXFocusedWindowAttribute) ?? element(app, kAXMainWindowAttribute) }
        let fenster = kinder(wert(app, kAXWindowsAttribute))
        if let passend = fenster.first(where: { (text(wert($0, kAXTitleAttribute)) ?? "").contains(titel) }) { return passend }
        let liste = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        guard let eintrag = liste.first(where: { (($0[kCGWindowName as String] as? String) ?? "").contains(titel) }),
              let grenzen = eintrag[kCGWindowBounds as String], let gesucht = CGRect(dictionaryRepresentation: grenzen as! CFDictionary)
        else { return nil }
        return fenster.first { f in
            guard let r = rahmen(f) else { return false }
            return abs(r.minX - gesucht.minX) < 4 && abs(r.minY - gesucht.minY) < 4 && abs(r.width - gesucht.width) < 4
        }
    }

    private static func kurzname(_ rolle: String, _ unterrolle: String?) -> String {
        if unterrolle == "AXTabButton" { return "Tab" }
        if unterrolle == "AXSearchField" { return "SearchField" }
        return rolle.hasPrefix("AX") ? String(rolle.dropFirst(2)) : rolle
    }

    static func fokusFenster(pid: pid_t, titel: String? = nil) -> (titel: String, rahmen: CGRect)? {
        let app = AXUIElementCreateApplication(pid)
        guard let fenster = fensterElement(app, titel: titel),
              let r = rahmen(fenster) else { return nil }
        return (text(wert(fenster, kAXTitleAttribute)) ?? "", r)
    }

    private struct BildErgebnis: Sendable {
        var jpeg: Data?
        var groesse = CGSize.zero
        var zeilen: [Stelle] = []
        var bildMs = 0
        var textMs = 0
        var verkleinernMs = 0
        var hinweis: String?
        var huelle: BildHuelle?
    }

    private struct BildHuelle: @unchecked Sendable { let bild: CGImage }

    struct FensterKandidat: Sendable {
        var ebene: Int
        var rahmen: CGRect
        var titel: String
        var sichtbar: Bool
    }

    nonisolated static func fensterWahl(_ alle: [FensterKandidat], rahmen: CGRect, titel: String) -> Int? {
        let reihe = alle.indices.filter { alle[$0].rahmen.width > 50 }
            .sorted { a, b in alle[a].sichtbar != alle[b].sichtbar ? alle[a].sichtbar : a < b }
        let gleicheLage = reihe.filter { i in
            let f = alle[i].rahmen
            return abs(f.minX - rahmen.minX) < 4 && abs(f.minY - rahmen.minY) < 4 && abs(f.width - rahmen.width) < 4
        }
        return gleicheLage.first { !titel.isEmpty && alle[$0].titel.contains(titel) }
            ?? gleicheLage.first { alle[$0].ebene == 0 }
            ?? gleicheLage.first
            ?? reihe.first { alle[$0].ebene == 0 }
    }

    private static func bildUndText(pid: pid_t, fensterRahmen: CGRect, titel: String) async -> BildErgebnis {
        var e = BildErgebnis()
        guard CGPreflightScreenCaptureAccess() else {
            e.hinweis = L("no Screen Recording permission")
            return e
        }
        let start = Date()
        do {
            let inhalt = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            let eigene = inhalt.windows.filter { $0.owningApplication?.processID == pid }
            let kandidaten = eigene.map { FensterKandidat(ebene: $0.windowLayer, rahmen: $0.frame, titel: $0.title ?? "", sichtbar: $0.isOnScreen) }
            guard let wahl = fensterWahl(kandidaten, rahmen: fensterRahmen, titel: titel) else {
                e.hinweis = L("no window found for the picture")
                return e
            }
            let fenster = eigene[wahl]
            let filter = SCContentFilter(desktopIndependentWindow: fenster)
            let einstellung = SCStreamConfiguration()
            let massstab = CGFloat(filter.pointPixelScale)
            einstellung.width = Int(filter.contentRect.width * massstab)
            einstellung.height = Int(filter.contentRect.height * massstab)
            einstellung.showsCursor = false
            einstellung.ignoreShadowsSingleWindow = true
            let bild = BildHuelle(bild: try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: einstellung))
            e.bildMs = millisekunden(seit: start)
            e.huelle = bild

            let rahmen = fenster.frame
            async let text = messen { texterkennung(bild, fensterRahmen: rahmen) }
            async let klein = messen { fuerClaude(bild) }
            let (zeilen, textMs) = await text
            let (verkleinert, kleinMs) = await klein
            e.zeilen = zeilen
            e.textMs = textMs
            e.jpeg = verkleinert?.daten
            e.groesse = verkleinert?.groesse ?? .zero
            e.verkleinernMs = kleinMs
        } catch {
            e.hinweis = L("picture: %@", error.localizedDescription)
        }
        return e
    }

    private static func texterkennung(_ huelle: BildHuelle, fensterRahmen: CGRect) -> [Stelle] {
        let anfrage = VNRecognizeTextRequest()
        anfrage.recognitionLevel = .accurate
        anfrage.usesLanguageCorrection = false
        anfrage.recognitionLanguages = ["de-DE", "en-US"]
        do {
            try VNImageRequestHandler(cgImage: huelle.bild, options: [:]).perform([anfrage])
        } catch {
            return []
        }
        var zeilen: [Stelle] = []
        for beobachtung in anfrage.results ?? [] {
            guard let kandidat = beobachtung.topCandidates(1).first, kandidat.confidence >= 0.3 else { continue }
            let inhalt = kandidat.string.trimmingCharacters(in: .whitespaces)
            guard !inhalt.isEmpty else { continue }
            let b = beobachtung.boundingBox
            let r = CGRect(x: fensterRahmen.minX + b.minX * fensterRahmen.width,
                           y: fensterRahmen.minY + (1 - b.maxY) * fensterRahmen.height,
                           width: b.width * fensterRahmen.width,
                           height: b.height * fensterRahmen.height)
            zeilen.append(Stelle(nummer: "", art: "Text", name: String(inhalt.prefix(160)), rahmen: r))
        }
        return zeilen.sorted {
            abs($0.rahmen.midY - $1.rahmen.midY) > 4 ? $0.rahmen.midY < $1.rahmen.midY : $0.rahmen.minX < $1.rahmen.minX
        }
    }

    private static func pngDaten(_ bild: CGImage) -> Data? {
        let daten = NSMutableData()
        guard let ziel = CGImageDestinationCreateWithData(daten, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(ziel, bild, nil)
        return CGImageDestinationFinalize(ziel) ? daten as Data : nil
    }

    static func istHell(_ jpeg: Data?) -> Bool {
        guard let jpeg, let quelle = CGImageSourceCreateWithData(jpeg as CFData, nil), let bild = CGImageSourceCreateImageAtIndex(quelle, 0, nil),
              let c = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
        c.draw(bild, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (c.data?.load(as: UInt8.self) ?? 0) > 128
    }

    private static func fuerClaude(_ huelle: BildHuelle, kante: CGFloat = maxBildkante) -> (daten: Data, groesse: CGSize)? {
        let bild = huelle.bild
        let breite = CGFloat(bild.width), hoehe = CGFloat(bild.height)
        let faktor = min(1, kante / max(breite, hoehe))
        let neuB = Int((breite * faktor).rounded()), neuH = Int((hoehe * faktor).rounded())
        guard let farbraum = CGColorSpace(name: CGColorSpace.sRGB),
              let leinwand = CGContext(data: nil, width: neuB, height: neuH, bitsPerComponent: 8, bytesPerRow: 0,
                                       space: farbraum, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        leinwand.interpolationQuality = .high
        leinwand.draw(bild, in: CGRect(x: 0, y: 0, width: neuB, height: neuH))
        guard let klein = leinwand.makeImage() else { return nil }
        let daten = NSMutableData()
        guard let ziel = CGImageDestinationCreateWithData(daten, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(ziel, klein, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(ziel) else { return nil }
        return (daten as Data, CGSize(width: neuB, height: neuH))
    }

    @MainActor
    static func weckeFreigegebeneElectronApps() {
        for app in NSWorkspace.shared.runningApplications { weckeAuf(app) }
    }

    @MainActor
    static func weckeAuf(_ app: NSRunningApplication) {
        guard darfHinsehen(app.bundleIdentifier), let ort = app.bundleURL,
              FileManager.default.fileExists(atPath: ort.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path)
        else { return }
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(app.processIdentifier), "AXManualAccessibility" as CFString,
                                     true as CFTypeRef)
    }

    private static func wert(_ el: AXUIElement, _ attribut: String) -> AnyObject? {
        var w: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attribut as CFString, &w) == .success else { return nil }
        return w
    }

    private static func element(_ el: AXUIElement, _ attribut: String) -> AXUIElement? {
        guard let w = wert(el, attribut), CFGetTypeID(w) == AXUIElementGetTypeID() else { return nil }
        return (w as! AXUIElement)
    }

    private static func kinder(_ w: AnyObject?) -> [AXUIElement] {
        guard let w, CFGetTypeID(w) == CFArrayGetTypeID() else { return [] }
        return (w as! NSArray).compactMap { kind in
            let o = kind as AnyObject
            return CFGetTypeID(o) == AXUIElementGetTypeID() ? (o as! AXUIElement) : nil
        }
    }

    private static func text(_ w: AnyObject?) -> String? {
        guard let w, CFGetTypeID(w) == CFStringGetTypeID() else { return nil }
        var zeichen = String.UnicodeScalarView()
        zeichen.append(contentsOf: ((w as! CFString) as String).unicodeScalars.filter {
            $0.properties.generalCategory != .privateUse && $0.properties.generalCategory != .format
        })
        let sauber = String(zeichen).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return sauber.isEmpty ? nil : String(sauber.prefix(80))
    }

    static func texterkennungAufwaermen() {
        guard let leinwand = CGContext(data: nil, width: 200, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
        leinwand.setFillColor(gray: 1, alpha: 1)
        leinwand.fill(CGRect(x: 0, y: 0, width: 200, height: 40))
        leinwand.setFillColor(gray: 0, alpha: 1)
        leinwand.fill(CGRect(x: 10, y: 10, width: 60, height: 20))
        guard let bild = leinwand.makeImage() else { return }
        _ = texterkennung(BildHuelle(bild: bild), fensterRahmen: CGRect(x: 0, y: 0, width: 200, height: 40))
    }

    private static func rahmen(_ el: AXUIElement) -> CGRect? {
        rahmen(position: wert(el, kAXPositionAttribute), groesse: wert(el, kAXSizeAttribute))
    }

    private static func rahmen(position: AnyObject?, groesse: AnyObject?) -> CGRect? {
        guard let position, let groesse, CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(groesse) == AXValueGetTypeID()
        else { return nil }
        var punkt = CGPoint.zero
        var masse = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &punkt), AXValueGetValue(groesse as! AXValue, .cgSize, &masse)
        else { return nil }
        return CGRect(origin: punkt, size: masse)
    }

    private static func messen<T: Sendable>(_ arbeit: () -> T) -> (T, Int) {
        let start = Date()
        let ergebnis = arbeit()
        return (ergebnis, millisekunden(seit: start))
    }
}

func millisekunden(seit start: Date) -> Int {
    Int((Date().timeIntervalSince(start) * 1000).rounded())
}
