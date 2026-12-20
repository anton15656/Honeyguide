import AppKit

@MainActor
final class Kopierknopf: Ebene {
    var beimKlick: (() -> Void)?
    var beimZustand: ((_ schwebt: Bool, _ gedrueckt: Bool) -> Void)?
    private var gedrueckt = false
    private var schwebt = false

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 60, height: 20), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.overlayWindow)))
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        isOpaque = false
        hasShadow = false
        backgroundColor = NSColor(white: 1, alpha: 1.0 / 255)
        ignoresMouseEvents = false
        let flaeche = Knopfflaeche(frame: NSRect(x: 0, y: 0, width: 60, height: 20))
        flaeche.beimSchweben = { [weak self] drauf in
            guard let self else { return }
            self.schwebt = drauf
            if !drauf { self.gedrueckt = false }
            self.beimZustand?(self.schwebt, self.gedrueckt)
        }
        contentView = flaeche
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            gedrueckt = true
            beimZustand?(schwebt, true)
        case .leftMouseUp:
            let drauf = contentView.map { $0.bounds.contains($0.convert(event.locationInWindow, from: nil)) } ?? false
            let klick = gedrueckt && drauf
            gedrueckt = false
            beimZustand?(schwebt, false)
            if klick { beimKlick?() }
        case .leftMouseDragged, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
            break
        default:
            super.sendEvent(event)
        }
    }

    func stellen(_ rahmen: CGRect, ueber karte: NSWindow?) {
        let hauptHoehe = NSScreen.screens.first?.frame.height ?? 0
        let ziel = NSRect(x: rahmen.minX, y: hauptHoehe - rahmen.maxY, width: rahmen.width, height: rahmen.height)
        if frame != ziel { setFrame(ziel, display: false) }
        if let karte, karte.isVisible {
            order(.above, relativeTo: karte.windowNumber)
        } else {
            orderFrontRegardless()
        }
    }

}

private final class Knopfflaeche: NSView {
    var beimSchweben: ((Bool) -> Void)?
    private var bereich: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let bereich { removeTrackingArea(bereich) }
        let neu = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(neu)
        bereich = neu
    }

    override func mouseEntered(with event: NSEvent) { beimSchweben?(true) }
    override func mouseExited(with event: NSEvent) { beimSchweben?(false) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
