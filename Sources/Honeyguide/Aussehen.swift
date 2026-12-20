import AppKit
import SwiftUI

enum Aussehen {

    static var dunkel: Bool {
        switch Einstellungen.erscheinungsbild {
        case .hell: return false
        case .dunkel: return true
        case .system: return UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        }
    }
    static var bewegungReduzieren: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var transparenzReduzieren: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
    static var kontrastErhoehen: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }

    static var appearance: NSAppearance? { NSAppearance(named: dunkel ? .darkAqua : .aqua) }

    static let einstellungsKennung = NSUserInterfaceItemIdentifier("honeyguide.einstellungen")

    @MainActor static func anwenden() {
        let a = appearance
        for w in NSApp.windows where w is Ebene || w is Ebenenfenster || w.identifier == einstellungsKennung { w.appearance = a }
    }

    enum Stil: CaseIterable {
        case titel2, titel3, ueberschrift, text, hinweis, klein
        var groesse: CGFloat {
            switch self {
            case .titel2: return 17
            case .titel3: return 15
            case .ueberschrift, .text: return 13
            case .hinweis: return 12
            case .klein: return 11
            }
        }
        var textStyle: NSFont.TextStyle {
            switch self {
            case .titel2: return .title2
            case .titel3: return .title3
            case .ueberschrift: return .headline
            case .text: return .body
            case .hinweis: return .callout
            case .klein: return .subheadline
            }
        }
        var swiftUI: Font.TextStyle {
            switch self {
            case .titel2: return .title2
            case .titel3: return .title3
            case .ueberschrift: return .headline
            case .text: return .body
            case .hinweis: return .callout
            case .klein: return .subheadline
            }
        }
    }

    static func vogel(hoehe: CGFloat) -> NSImage? {
        guard let bild = Bundle.main.image(forResource: "MenuBarIcon"), let kopie = bild.copy() as? NSImage, bild.size.height > 0 else { return nil }
        kopie.size = NSSize(width: hoehe * bild.size.width / bild.size.height, height: hoehe)
        kopie.isTemplate = true
        kopie.accessibilityDescription = "Honeyguide"
        return kopie
    }

    static func schrift(_ s: Stil, _ gewicht: NSFont.Weight = .regular) -> NSFont {
        let basis = NSFont.preferredFont(forTextStyle: s.textStyle)
        return NSFont.systemFont(ofSize: basis.pointSize, weight: s == .ueberschrift && gewicht == .regular ? .semibold : gewicht)
    }

    static func mono(_ s: Stil, _ gewicht: NSFont.Weight = .regular) -> NSFont {
        NSFont.monospacedSystemFont(ofSize: NSFont.preferredFont(forTextStyle: s.textStyle).pointSize, weight: gewicht)
    }

    static func font(_ s: Stil, _ gewicht: Font.Weight = .regular, mono: Bool = false) -> Font {
        .system(s.swiftUI, design: mono ? .monospaced : .default, weight: gewicht)
    }

    struct Palette: Sendable {
        let dunkel: Bool
        let kontrast: Bool
        let deckend: Bool

        var grund: NSColor { dunkel ? NSColor(srgbRed: 0.11, green: 0.11, blue: 0.13, alpha: deckung) : NSColor(srgbRed: 0.975, green: 0.975, blue: 0.98, alpha: deckung) }
        var deckung: CGFloat { deckend ? 1 : (dunkel ? 0.92 : 0.94) }
        var text: NSColor { dunkel ? NSColor(white: 1, alpha: kontrast ? 1 : 0.93) : NSColor(white: 0, alpha: kontrast ? 1 : 0.88) }
        var text2: NSColor { dunkel ? NSColor(white: 1, alpha: kontrast ? 0.85 : 0.68) : NSColor(white: 0, alpha: kontrast ? 0.8 : 0.62) }
        var rand: NSColor { dunkel ? NSColor(white: 1, alpha: kontrast ? 0.55 : 0.18) : NSColor(white: 0, alpha: kontrast ? 0.5 : 0.14) }
        var randBreite: CGFloat { kontrast ? 1 : 0.5 }
        var feld: NSColor { Self.grau(dunkel ? 43 : 242) }
        var feldRand: NSColor { kontrast ? rand : Self.grau(dunkel ? 69 : 228) }
        private static func grau(_ wert: CGFloat) -> NSColor { NSColor(srgbRed: wert / 255, green: wert / 255, blue: wert / 255, alpha: 1) }
        var flaeche: NSColor { dunkel ? NSColor(white: 1, alpha: 0.10) : NSColor(white: 0, alpha: 0.06) }
        var flaecheStark: NSColor { dunkel ? NSColor(white: 1, alpha: 0.18) : NSColor(white: 0, alpha: 0.12) }
        var codeGrund: NSColor { dunkel ? NSColor(white: 0, alpha: 0.34) : NSColor(white: 0, alpha: 0.045) }
        var schatten: Float { dunkel ? 0.28 : 0.16 }

        func stift(_ name: String?) -> NSColor {
            let name = Einstellungen.farbname(name)
            if dunkel {
                switch name {
                case "rot": return NSColor(srgbRed: 1.00, green: 0.52, blue: 0.52, alpha: 1)
                case "gruen", "grün": return NSColor(srgbRed: 0.36, green: 0.84, blue: 0.54, alpha: 1)
                case "blau": return NSColor(srgbRed: 0.42, green: 0.71, blue: 1.00, alpha: 1)
                case "gelb": return NSColor(srgbRed: 1.00, green: 0.84, blue: 0.40, alpha: 1)
                case "lila": return NSColor(srgbRed: 0.76, green: 0.62, blue: 1.00, alpha: 1)
                default: return NSColor(srgbRed: 1.00, green: 0.72, blue: 0.30, alpha: 1)
                }
            }
            switch name {
            case "rot": return NSColor(srgbRed: 0.66, green: 0.08, blue: 0.08, alpha: 1)
            case "gruen", "grün": return NSColor(srgbRed: 0.05, green: 0.42, blue: 0.20, alpha: 1)
            case "blau": return NSColor(srgbRed: 0.00, green: 0.33, blue: 0.70, alpha: 1)
            case "gelb": return NSColor(srgbRed: 0.45, green: 0.33, blue: 0.00, alpha: 1)
            case "lila": return NSColor(srgbRed: 0.42, green: 0.20, blue: 0.70, alpha: 1)
            default: return NSColor(srgbRed: 0.56, green: 0.25, blue: 0.00, alpha: 1)
            }
        }

        func aufStift(_ name: String?) -> NSColor { dunkel ? NSColor(white: 0, alpha: 0.88) : NSColor(white: 1, alpha: 1) }

        func code(_ art: Erklaerung.CodeArt) -> NSColor {
            if dunkel {
                switch art {
                case .normal: return NSColor(srgbRed: 0.86, green: 0.87, blue: 0.90, alpha: 1)
                case .kommentar: return NSColor(srgbRed: 0.56, green: 0.68, blue: 0.56, alpha: 1)
                case .text: return NSColor(srgbRed: 0.87, green: 0.68, blue: 0.56, alpha: 1)
                case .zahl: return NSColor(srgbRed: 0.71, green: 0.84, blue: 0.66, alpha: 1)
                case .wort: return NSColor(srgbRed: 0.77, green: 0.60, blue: 0.87, alpha: 1)
                case .variable: return NSColor(srgbRed: 0.61, green: 0.80, blue: 0.96, alpha: 1)
                }
            }
            switch art {
            case .normal: return NSColor(srgbRed: 0.13, green: 0.13, blue: 0.16, alpha: 1)
            case .kommentar: return NSColor(srgbRed: 0.24, green: 0.40, blue: 0.24, alpha: 1)
            case .text: return NSColor(srgbRed: 0.62, green: 0.22, blue: 0.06, alpha: 1)
            case .zahl: return NSColor(srgbRed: 0.12, green: 0.40, blue: 0.10, alpha: 1)
            case .wort: return NSColor(srgbRed: 0.48, green: 0.14, blue: 0.58, alpha: 1)
            case .variable: return NSColor(srgbRed: 0.05, green: 0.32, blue: 0.60, alpha: 1)
            }
        }
    }

    static var palette: Palette { Palette(dunkel: dunkel, kontrast: kontrastErhoehen, deckend: transparenzReduzieren) }

    static func dynamisch(_ waehle: @escaping @Sendable (Palette) -> NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let dunkel = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return MainActor.assumeIsolated { waehle(Palette(dunkel: dunkel, kontrast: kontrastErhoehen, deckend: transparenzReduzieren)) }
        })
    }

    static func luminanz(_ c: NSColor) -> CGFloat {
        guard let s = c.usingColorSpace(.sRGB) else { return 0 }
        func kanal(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * kanal(s.redComponent) + 0.7152 * kanal(s.greenComponent) + 0.0722 * kanal(s.blueComponent)
    }

    static func ueber(_ oben: NSColor, _ unten: NSColor) -> NSColor {
        guard let o = oben.usingColorSpace(.sRGB), let u = unten.usingColorSpace(.sRGB) else { return oben }
        let a = o.alphaComponent
        return NSColor(srgbRed: o.redComponent * a + u.redComponent * (1 - a), green: o.greenComponent * a + u.greenComponent * (1 - a),
                       blue: o.blueComponent * a + u.blueComponent * (1 - a), alpha: 1)
    }

    static func kontrast(_ a: NSColor, _ b: NSColor) -> CGFloat {
        let la = luminanz(a), lb = luminanz(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

}
