import AppKit
import SwiftUI

@MainActor
final class Zettel: Ebene {
    let modell = ErklaerModell()
    private let ansicht: KlickAnsicht<ZettelAnsicht>
    static let breiten: [CGFloat] = [400, 520, 640]

    init() {
        ansicht = KlickAnsicht(rootView: ZettelAnsicht(modell: modell))
        super.init(contentRect: NSRect(x: 0, y: 0, width: 520, height: 120), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.overlayWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        ansicht.sizingOptions = []
        contentView = ansicht
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func groessen(schirm: CGRect) -> [CGSize] {
        let grenze = min(760, schirm.width * 0.62)
        let bedarf = modell.sichtbar.map { Erklaerung.wunschBreite($0, grenze: grenze, basis: 0) }.max() ?? 0
        var breiten = Self.breiten.map { min(max($0, bedarf), grenze) }
        breiten = Array(Set(breiten)).sorted()
        let alt = modell.breite
        defer { modell.breite = alt }
        return breiten.map { b in
            modell.breite = b
            return CGSize(width: b, height: min(ZettelAnsicht.hoehe(modell), schirm.height - 24))
        }
    }

    func zeigen(bei rahmen: CGRect, animiert: Bool) {
        appearance = Aussehen.appearance
        modell.breite = rahmen.width
        modell.hoeheGrenze = rahmen.height - ZettelAnsicht.innen.top - ZettelAnsicht.innen.bottom
        modell.inhaltHoehe = max(modell.inhaltHoehe, 1)
        let hauptHoehe = NSScreen.screens.first?.frame.height ?? 0
        let f = NSRect(x: rahmen.minX, y: hauptHoehe - rahmen.maxY, width: rahmen.width, height: rahmen.height)
        if isVisible, animiert, !Aussehen.bewegungReduzieren, f.origin != frame.origin {
            NSAnimationContext.runAnimationGroup { k in
                k.duration = 0.18
                k.timingFunction = CAMediaTimingFunction(name: .easeOut)
                animator().setFrame(f, display: true)
            }
        } else {
            setFrame(f, display: true)
        }
        orderFrontRegardless()
        invalidateShadow()
    }

    var rahmenOben: CGRect {
        let hauptHoehe = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: frame.minX, y: hauptHoehe - frame.maxY, width: frame.width, height: frame.height)
    }

    func weg() {
        orderOut(nil)
        modell.karten = []
    }

    static func bild(_ modell: ErklaerModell, groesse: CGSize, massstab: CGFloat) -> CGImage? {
        modell.breite = groesse.width
        modell.hoeheGrenze = groesse.height - ZettelAnsicht.innen.top - ZettelAnsicht.innen.bottom
        let stapel = NSHostingView(rootView: ErklaerStapel(modell: modell))
        stapel.appearance = Aussehen.appearance
        modell.inhaltHoehe = ceil(stapel.fittingSize.height)
        let fenster = NSWindow(contentRect: NSRect(origin: .zero, size: groesse), styleMask: .borderless, backing: .buffered, defer: false)
        fenster.isOpaque = false
        fenster.backgroundColor = .clear
        fenster.appearance = Aussehen.appearance
        let v = NSHostingView(rootView: ZettelAnsicht(modell: modell))
        v.frame = NSRect(origin: .zero, size: groesse)
        fenster.contentView = v
        v.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        v.layoutSubtreeIfNeeded()
        let b = Int(groesse.width * massstab), h = Int(groesse.height * massstab)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: b, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = groesse
        v.cacheDisplay(in: v.bounds, to: rep)
        fenster.close()
        return rep.cgImage
    }
}

final class KlickAnsicht<Inhalt: View>: NSHostingView<Inhalt> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
