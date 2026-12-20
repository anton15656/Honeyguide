import AppKit

struct Feldlage: Equatable {
    enum Zustand: Equatable, Sendable { case zu, offen, amRand }
    enum Ereignis: Equatable, Sendable {
        case rufen
        case neueFrage
        case antwortSteht(feldUnveraendert: Bool)
        case antwortImFeld
        case klickWoanders
        case schliessen
    }

    private(set) var zustand = Zustand.zu
    private var antwortAussen = false
    private var schonAmRand = false

    @discardableResult
    mutating func melden(_ e: Ereignis) -> Zustand {
        switch e {
        case .rufen:
            zustand = .offen
        case .neueFrage:
            antwortAussen = false
            schonAmRand = false
            zustand = .offen
        case .antwortSteht(let unveraendert):
            antwortAussen = true
            if zustand == .offen, !schonAmRand, unveraendert {
                zustand = .amRand
                schonAmRand = true
            }
        case .antwortImFeld:
            antwortAussen = false
        case .klickWoanders:
            if zustand == .offen, antwortAussen { zustand = .amRand }
        case .schliessen:
            zustand = .zu
            antwortAussen = false
            schonAmRand = false
        }
        return zustand
    }
}

@MainActor
final class Schnipsel: Ebene {
    var beimKlick: (() -> Void)?
    nonisolated static let breite: CGFloat = 28
    nonisolated static let breiteOffen: CGFloat = 36
    nonisolated static let hoehe: CGFloat = 56
    nonisolated static let hoeheAnteil: CGFloat = 0.85

    private let ansicht = SchnipselAnsicht()
    private var sicht = NSRect.zero

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.breite, height: Self.hoehe), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.overlayWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        contentView = ansicht
        ansicht.beimKlick = { [weak self] in self?.beimKlick?() }
        ansicht.beimSchweben = { [weak self] an in self?.schweben(an) }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    nonisolated static func rahmen(in sicht: NSRect, breite: CGFloat = breite) -> NSRect {
        NSRect(x: sicht.maxX - breite, y: (sicht.minY + sicht.height * hoeheAnteil - hoehe / 2).rounded(), width: breite, height: hoehe)
    }

    nonisolated static func rahmenOben(in schirm: CGRect) -> CGRect {
        CGRect(x: schirm.maxX - breiteOffen, y: (schirm.minY + schirm.height * (1 - hoeheAnteil) - hoehe / 2).rounded(), width: breiteOffen, height: hoehe)
    }

    func farbenAuffrischen() {
        appearance = Aussehen.appearance
        ansicht.farbenAuffrischen()
    }

    func zeigen(in sicht: NSRect) {
        self.sicht = sicht
        farbenAuffrischen()
        let neu = !isVisible
        setFrame(Self.rahmen(in: sicht), display: true)
        if neu, !Ausblenden.aktiv {
            alphaValue = 0
            orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { k in
                k.duration = 0.18
                animator().alphaValue = 1
            }
        } else {
            alphaValue = 1
            orderFrontRegardless()
        }
        invalidateShadow()
    }

    func weg() {
        ansicht.schwebt = false
        orderOut(nil)
    }

    private func schweben(_ an: Bool) {
        guard isVisible else { return }
        let ziel = Self.rahmen(in: sicht, breite: an ? Self.breiteOffen : Self.breite)
        if Aussehen.bewegungReduzieren {
            setFrame(ziel, display: true)
        } else {
            NSAnimationContext.runAnimationGroup { k in
                k.duration = 0.12
                k.timingFunction = CAMediaTimingFunction(name: .easeOut)
                animator().setFrame(ziel, display: true)
            }
        }
        invalidateShadow()
    }
}

final class SchnipselAnsicht: NSView {
    var beimKlick: (() -> Void)?
    var beimSchweben: ((Bool) -> Void)?
    var schwebt = false
    private let form = CAShapeLayer()
    private let symbol = NSImageView()
    private var spur: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(form)
        let konfig = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        symbol.image = Aussehen.vogel(hoehe: 14) ?? NSImage(systemSymbolName: "sparkle", accessibilityDescription: nil)?.withSymbolConfiguration(konfig)
        symbol.imageScaling = .scaleNone
        addSubview(symbol)
        toolTip = L("Bring back question and answer")
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(L("Honeyguide: bring back question and answer"))
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @MainActor
    func farbenAuffrischen() {
        let p = Aussehen.palette
        form.fillColor = p.grund.cgColor
        form.strokeColor = p.rand.cgColor
        form.lineWidth = p.randBreite
        symbol.contentTintColor = p.stift(nil)
    }

    override func layout() {
        super.layout()
        form.frame = bounds
        form.path = CGPath(roundedRect: CGRect(x: 0.5, y: 0.5, width: bounds.width + 12, height: bounds.height - 1), cornerWidth: 10, cornerHeight: 10, transform: nil)
        let s: CGFloat = 18
        symbol.frame = NSRect(x: 5, y: (bounds.height - s) / 2, width: s, height: s)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let spur { removeTrackingArea(spur) }
        let neu = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(neu)
        spur = neu
    }

    override func mouseEntered(with event: NSEvent) {
        schwebt = true
        NSCursor.pointingHand.set()
        beimSchweben?(true)
    }

    override func mouseExited(with event: NSEvent) {
        schwebt = false
        NSCursor.arrow.set()
        beimSchweben?(false)
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        NSCursor.arrow.set()
        beimKlick?()
    }

    override func accessibilityPerformPress() -> Bool {
        beimKlick?()
        return true
    }
}
