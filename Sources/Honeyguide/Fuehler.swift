import AppKit
import ApplicationServices
@preconcurrency import ScreenCaptureKit

struct FensterEintrag: Sendable, Equatable {
    let nummer: UInt32
    let pid: pid_t
    let besitzer: String
    let titel: String
    let ebene: Int
    let rahmen: CGRect

    var istMenue: Bool { ebene == Int(CGWindowLevelForKey(.popUpMenuWindow)) }
}

struct Lage: Sendable {
    var pid: pid_t
    var appName: String
    var bundleID: String?
    var fenster: [FensterEintrag] = []
    var fremdDarueber: [FensterEintrag] = []
    var schirm: CGRect
    var schirmNummer: CGDirectDisplayID
    var leistenHoehe: CGFloat = 0

    var hauptfenster: FensterEintrag? { fenster.first { $0.ebene == 0 } ?? fenster.first }
    var fensterTitel: String { hauptfenster?.titel ?? "" }
    var menueOffen: Bool { fenster.contains(where: \.istMenue) }
}

struct Schirmbild: @unchecked Sendable {
    let bild: CGImage
    let lage: Lage
    let ganzerBildschirm: Bool
    let ms: Int
    var deckung: Deckung? = nil
}

struct Deckung: Sendable {
    static let breite = 96, hoehe = 64
    let zellen: [Bool]

    func gezeichnet(x: CGFloat, y: CGFloat) -> Bool {
        let b = Self.breite, h = Self.hoehe
        let cx = min(b - 1, max(0, Int(x * CGFloat(b)))), cy = min(h - 1, max(0, Int(y * CGFloat(h))))
        for ny in max(0, cy - 1)...min(h - 1, cy + 1) {
            for nx in max(0, cx - 1)...min(b - 1, cx + 1) where zellen[ny * b + nx] { return true }
        }
        return false
    }

    static func aus(_ roh: CGImage) -> Deckung? {
        let b = breite, h = hoehe
        var farben = [UInt8](repeating: 0, count: b * h * 4)
        let gemalt = farben.withUnsafeMutableBytes { puffer -> Bool in
            guard let raum = CGColorSpace(name: CGColorSpace.sRGB),
                  let c = CGContext(data: puffer.baseAddress, width: b, height: h, bitsPerComponent: 8, bytesPerRow: b * 4, space: raum,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.interpolationQuality = .medium
            c.draw(roh, in: CGRect(x: 0, y: 0, width: b, height: h))
            return true
        }
        guard gemalt else { return nil }
        let zellen = (0..<(b * h)).map { i -> Bool in farben[i * 4 + 3] > 8 }
        return Deckung(zellen: zellen)
    }
}

@MainActor
final class Fuehler {
    nonisolated static let kanteFuerModell = 1366

    private var filter: [String: SCContentFilter] = [:]
    var rueckfallNur: (() -> [pid_t])?

    static func lage(pid: pid_t, appName: String, bundleID: String?) -> Lage {
        let roh = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let alle: [FensterEintrag] = roh.compactMap { f in
            guard let nummer = (f[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let besitzer = (f[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let grenzen = f[kCGWindowBounds as String], let rahmen = CGRect(dictionaryRepresentation: grenzen as! CFDictionary),
                  ((f[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1) > 0, rahmen.width >= 2, rahmen.height >= 2 else { return nil }
            return FensterEintrag(nummer: nummer, pid: besitzer, besitzer: f[kCGWindowOwnerName as String] as? String ?? "",
                                  titel: f[kCGWindowName as String] as? String ?? "", ebene: (f[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0,
                                  rahmen: rahmen)
        }
        let eigene = alle.filter { $0.pid == pid }

        var anzahl: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &anzahl)
        var nummern = [CGDirectDisplayID](repeating: 0, count: Int(anzahl))
        CGGetActiveDisplayList(anzahl, &nummern, &anzahl)
        let bezug = (eigene.first { $0.ebene == 0 } ?? eigene.first)?.rahmen
        func flaeche(_ r: CGRect) -> CGFloat { r.isNull ? 0 : r.width * r.height }
        let schirmNummer = bezug.flatMap { b in nummern.max { flaeche(CGDisplayBounds($0).intersection(b)) < flaeche(CGDisplayBounds($1).intersection(b)) } }
            ?? CGMainDisplayID()
        let schirm = CGDisplayBounds(schirmNummer)

        var lage = Lage(pid: pid, appName: appName, bundleID: bundleID, schirm: schirm, schirmNummer: schirmNummer)
        lage.fenster = eigene.filter { $0.rahmen.intersects(schirm) }
        let leistenEbene = Int(CGWindowLevelForKey(.mainMenuWindow))
        lage.leistenHoehe = alle.first { $0.ebene == leistenEbene && $0.rahmen.intersects(schirm) && abs($0.rahmen.minY - schirm.minY) < 1 }?.rahmen.height ?? 0
        let ich = ProcessInfo.processInfo.processIdentifier
        if let vorderstes = alle.firstIndex(where: { $0.pid == pid && $0.ebene == 0 }) {
            lage.fremdDarueber = alle[..<vorderstes].filter {
                $0.pid != pid && $0.pid != ich && (0..<20).contains($0.ebene) && $0.rahmen.intersects(schirm) && $0.rahmen.width >= 40 && $0.rahmen.height >= 40
            }
        }
        return lage
    }

    func bild(_ lage: Lage, kante: Int? = Fuehler.kanteFuerModell) async -> Schirmbild? {
        let start = Date()
        let ganz = lage.fenster.isEmpty
        let wieNormal = !ganz || rueckfallNur != nil
        guard let roh = await rohbild(lage, kante: kante, ganz: ganz),
              let fertig = Self.deckend(roh, leiste: !wieNormal || lage.schirm.height <= 0 ? 0 : lage.leistenHoehe / lage.schirm.height) else { return nil }
        return Schirmbild(bild: fertig, lage: lage, ganzerBildschirm: ganz, ms: millisekunden(seit: start), deckung: wieNormal ? Deckung.aus(roh) : nil)
    }

    func deckung(_ lage: Lage) async -> [(fenster: FensterEintrag, anteil: Double)]? {
        guard !lage.fenster.isEmpty, let roh = await rohbild(lage, kante: Self.kanteFuerModell, ganz: false),
              let raum = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let b = roh.width, h = roh.height
        var farben = [UInt8](repeating: 0, count: b * h * 4)
        let gezeichnet = farben.withUnsafeMutableBytes { puffer -> Bool in
            guard let c = CGContext(data: puffer.baseAddress, width: b, height: h, bitsPerComponent: 8, bytesPerRow: b * 4, space: raum,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.draw(roh, in: CGRect(x: 0, y: 0, width: b, height: h))
            return true
        }
        guard gezeichnet else { return nil }
        let je = CGFloat(b) / lage.schirm.width
        return lage.fenster.map { f in
            let r = f.rahmen.intersection(lage.schirm)
            let x0 = max(0, Int(((r.minX - lage.schirm.minX) * je).rounded(.up))), x1 = min(b, Int(((r.maxX - lage.schirm.minX) * je).rounded(.down)))
            let y0 = max(0, Int(((r.minY - lage.schirm.minY) * je).rounded(.up))), y1 = min(h, Int(((r.maxY - lage.schirm.minY) * je).rounded(.down)))
            guard x1 > x0, y1 > y0 else { return (f, 0) }
            var deckend = 0
            for y in y0..<y1 { for x in x0..<x1 where farben[(y * b + x) * 4 + 3] > 128 { deckend += 1 } }
            return (f, Double(deckend) / Double((x1 - x0) * (y1 - y0)))
        }
    }

    private func rohbild(_ lage: Lage, kante: Int?, ganz: Bool) async -> CGImage? {
        guard CGPreflightScreenCaptureAccess() else { return nil }
        for versuch in 0..<2 {
            do {
                let f = try await filterFuer(lage, ganz: ganz)
                let einstellung = SCStreamConfiguration()
                let massstab = CGFloat(f.pointPixelScale)
                let breite = lage.schirm.width * massstab, hoehe = lage.schirm.height * massstab
                let faktor = kante.map { min(1, CGFloat($0) / max(breite, hoehe)) } ?? 1
                einstellung.width = Int((breite * faktor).rounded())
                einstellung.height = Int((hoehe * faktor).rounded())
                einstellung.showsCursor = false
                return try await SCScreenshotManager.captureImage(contentFilter: f, configuration: einstellung)
            } catch {
                filter.removeAll()
                if versuch == 1 { return nil }
            }
        }
        return nil
    }

    private struct KeinSchirm: Error {}

    private func filterFuer(_ lage: Lage, ganz: Bool) async throws -> SCContentFilter {
        let nur = ganz ? rueckfallNur?().sorted() : nil
        let schluessel = nur.map { "nur-\($0.map(String.init).joined(separator: ","))-\(lage.schirmNummer)" } ?? "\(ganz ? 0 : lage.pid)-\(lage.schirmNummer)"
        if let f = filter[schluessel] { return f }
        let inhalt = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let schirm = inhalt.displays.first(where: { $0.displayID == lage.schirmNummer }) ?? inhalt.displays.first else { throw KeinSchirm() }
        let neu: SCContentFilter
        if let nur {
            let erlaubt = Set(nur)
            let apps = inhalt.applications.filter { erlaubt.contains($0.processID) || $0.bundleIdentifier == "com.apple.dock" }
            neu = SCContentFilter(display: schirm, including: apps, exceptingWindows: [])
            neu.includeMenuBar = true
        } else if !ganz, let app = inhalt.applications.first(where: { $0.processID == lage.pid }) {
            let dock = inhalt.applications.filter { $0.bundleIdentifier == "com.apple.dock" }
            neu = SCContentFilter(display: schirm, including: [app] + dock, exceptingWindows: [])
            neu.includeMenuBar = true
        } else {
            let ich = ProcessInfo.processInfo.processIdentifier
            let eigene = inhalt.applications.filter { $0.processID == ich }
            neu = SCContentFilter(display: schirm, excludingApplications: eigene, exceptingWindows: [])
            if eigene.isEmpty { return neu }
        }
        filter[schluessel] = neu
        return neu
    }

    nonisolated static func deckend(_ roh: CGImage, leiste: CGFloat) -> CGImage? {
        let b = roh.width, h = roh.height
        let eigener = roh.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
        func leinwand(_ raum: CGColorSpace) -> CGContext? {
            CGContext(data: nil, width: b, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: raum, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        }
        guard let c = eigener.flatMap(leinwand) ?? leinwand(CGColorSpaceCreateDeviceRGB()) else { return nil }
        c.setFillColor(CGColor(gray: 0, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: b, height: h))
        let streifen = Int((CGFloat(h) * leiste).rounded())
        if streifen > 0, schriftIstDunkel(roh, streifen: streifen) {
            c.setFillColor(CGColor(gray: 0.92, alpha: 1))
            c.fill(CGRect(x: 0, y: h - streifen, width: b, height: streifen))
        }
        c.draw(roh, in: CGRect(x: 0, y: 0, width: b, height: h))
        return c.makeImage()
    }

    private nonisolated static func schriftIstDunkel(_ roh: CGImage, streifen: Int) -> Bool {
        guard let oben = roh.cropping(to: CGRect(x: 0, y: 0, width: roh.width, height: streifen)),
              let raum = CGColorSpace(name: CGColorSpace.sRGB) else { return false }
        let b = 240, h = 8
        var farben = [UInt8](repeating: 0, count: b * h * 4)
        let gezeichnet = farben.withUnsafeMutableBytes { puffer -> Bool in
            guard let c = CGContext(data: puffer.baseAddress, width: b, height: h, bitsPerComponent: 8, bytesPerRow: b * 4, space: raum,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.draw(oben, in: CGRect(x: 0, y: 0, width: b, height: h))
            return true
        }
        guard gezeichnet else { return false }
        var deckung = 0.0, helligkeit = 0.0
        for i in 0..<(b * h) {
            deckung += Double(farben[i * 4 + 3])
            helligkeit += 0.299 * Double(farben[i * 4]) + 0.587 * Double(farben[i * 4 + 1]) + 0.114 * Double(farben[i * 4 + 2])
        }
        guard deckung > 0.005 * 255 * Double(b * h) else { return false }
        return helligkeit / deckung < 0.5
    }

    static func elementRahmen(bei punkt: CGPoint, pid: pid_t? = nil) -> CGRect? {
        guard AXIsProcessTrusted() else { return nil }
        let wurzel = pid.map { AXUIElementCreateApplication($0) } ?? AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(wurzel, 0.25)
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(wurzel, Float(punkt.x), Float(punkt.y), &element) == .success, let element else { return nil }
        var ort: CFTypeRef?, masse: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &ort) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &masse) == .success,
              let ort, let masse, CFGetTypeID(ort) == AXValueGetTypeID(), CFGetTypeID(masse) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero, g = CGSize.zero
        guard AXValueGetValue(ort as! AXValue, .cgPoint, &p), AXValueGetValue(masse as! AXValue, .cgSize, &g) else { return nil }
        let r = CGRect(origin: p, size: g)
        guard r.contains(punkt), r.width >= 4, r.height >= 4, r.width * r.height <= 60_000 else { return nil }
        return r
    }
}

struct Eingabe: Sendable {
    enum Art: String, Sendable { case klick, rechtsklick, zieh, scroll, taste }
    var art: Art
    var ort = CGPoint.zero
    var ende: CGPoint?
    var klicks = 1
    var enter = false
    var datum = Date()
}

@MainActor
final class Eingabefuehler {
    var beiEingabe: ((Eingabe) -> Void)?
    var enterErkennen: () -> Bool = { false }

    private var monitor: Any?
    private var gedrueckt: (ort: CGPoint, rechts: Bool)?
    private let ziehenAb: CGFloat = 8

    func starten() {
        beenden()
        let arten: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .scrollWheel, .keyDown]
        monitor = NSEvent.addGlobalMonitorForEvents(matching: arten) { [weak self] ereignis in
            MainActor.assumeIsolated { self?.verarbeite(ereignis) }
        }
    }

    func beenden() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        gedrueckt = nil
    }

    private func verarbeite(_ e: NSEvent) {
        let datum = Date(timeIntervalSinceNow: e.timestamp - ProcessInfo.processInfo.systemUptime)
        switch e.type {
        case .keyDown:
            guard !e.isARepeat else { return }
            let enter = enterErkennen() && (e.keyCode == 36 || e.keyCode == 76)
            beiEingabe?(Eingabe(art: .taste, enter: enter, datum: datum))
        case .scrollWheel:
            beiEingabe?(Eingabe(art: .scroll, ort: ort(e), datum: datum))
        case .leftMouseDown:
            gedrueckt = (ort(e), e.modifierFlags.contains(.control))
        case .rightMouseDown:
            gedrueckt = (ort(e), true)
        case .leftMouseUp, .rightMouseUp:
            let hier = ort(e)
            let start = gedrueckt ?? (hier, e.type == .rightMouseUp)
            gedrueckt = nil
            if hypot(hier.x - start.ort.x, hier.y - start.ort.y) > ziehenAb {
                beiEingabe?(Eingabe(art: .zieh, ort: start.ort, ende: hier, datum: datum))
            } else {
                beiEingabe?(Eingabe(art: start.rechts ? .rechtsklick : .klick, ort: hier, klicks: max(1, e.clickCount), datum: datum))
            }
        default:
            break
        }
    }

    private func ort(_ e: NSEvent) -> CGPoint {
        if let p = e.cgEvent?.location { return p }
        let hoehe = NSScreen.screens.first?.frame.height ?? 0
        let m = NSEvent.mouseLocation
        return CGPoint(x: m.x, y: hoehe - m.y)
    }
}
