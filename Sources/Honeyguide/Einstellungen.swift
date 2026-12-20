import AppKit
import Carbon.HIToolbox

enum Einstellungen {
    nonisolated(unsafe) static var speicher: UserDefaults = .standard
    static let geaendert = Notification.Name("HoneyguideEinstellungenGeaendert")

    private static func melden() { NotificationCenter.default.post(name: geaendert, object: nil) }

    static let markenfarben = ["orange", "blau", "lila", "gelb", "gruen"]

    static var markenfarbe: String {
        get { speicher.string(forKey: "markenfarbe").flatMap { markenfarben.contains($0) ? $0 : nil } ?? "orange" }
        set { speicher.set(newValue, forKey: "markenfarbe"); melden() }
    }

    static func farbname(_ name: String?) -> String? {
        let haupt = markenfarbe
        guard haupt != "orange" else { return name }
        let n = name == "grün" ? "gruen" : name
        if n == nil || n == "orange" { return haupt }
        if n == haupt { return "orange" }
        return name
    }

    enum Erscheinungsbild: String, CaseIterable, Sendable {
        case system, hell, dunkel
        var titel: String {
            switch self {
            case .system: return L("Like the Mac")
            case .hell: return L("Light")
            case .dunkel: return L("Dark")
            }
        }
    }

    static var erscheinungsbild: Erscheinungsbild {
        get { speicher.string(forKey: "erscheinungsbild").flatMap(Erscheinungsbild.init(rawValue:)) ?? .system }
        set { speicher.set(newValue.rawValue, forKey: "erscheinungsbild"); melden() }
    }

    enum Aufgabe: String, CaseIterable, Sendable {
        case rufen, ausblenden
        var titel: String { self == .rufen ? L("Call Honeyguide") : L("Hide and show all") }
        var standard: Tastenkuerzel { self == .rufen ? .doppel(.control) : .doppel(.option) }
        var schluessel: String { self == .rufen ? "kuerzelRufen" : "kuerzelAusblenden" }
    }

    static func kuerzel(_ a: Aufgabe) -> Tastenkuerzel {
        speicher.string(forKey: a.schluessel).flatMap(Tastenkuerzel.init(text:)) ?? a.standard
    }

    @discardableResult
    static func kuerzelSetzen(_ k: Tastenkuerzel, fuer a: Aufgabe) -> Bool {
        guard k.erlaubt, Aufgabe.allCases.allSatisfy({ $0 == a || kuerzel($0) != k }) else { return false }
        speicher.set(k.text, forKey: a.schluessel)
        melden()
        return true
    }

    static func kuerzelZuruecksetzen(_ a: Aufgabe) {
        speicher.removeObject(forKey: a.schluessel)
        melden()
    }
}

enum Tastenkuerzel: Equatable, Hashable, Sendable {
    case doppel(Sondertaste)
    case zusammen(sonder: UInt)
    case kombination(taste: UInt16, sonder: UInt)

    enum Sondertaste: String, CaseIterable, Sendable {
        case control, option, command, shift
        var codes: Set<UInt16> {
            switch self {
            case .control: return [59, 62]
            case .option: return [58, 61]
            case .command: return [55, 54]
            case .shift: return [56, 60]
            }
        }
        var flagge: NSEvent.ModifierFlags {
            switch self {
            case .control: return .control
            case .option: return .option
            case .command: return .command
            case .shift: return .shift
            }
        }
        var zeichen: String {
            switch self {
            case .control: return "⌃"
            case .option: return "⌥"
            case .command: return "⌘"
            case .shift: return "⇧"
            }
        }
        var name: String {
            switch self {
            case .control: return "Control"
            case .option: return "Option"
            case .command: return "Command"
            case .shift: return L("Shift")
            }
        }
        static func zuCode(_ code: UInt16) -> Sondertaste? { allCases.first { $0.codes.contains(code) } }
    }

    static let sonderMaske: NSEvent.ModifierFlags = [.command, .control, .option, .shift]

    static func sondertasten(_ flags: NSEvent.ModifierFlags) -> [Sondertaste] {
        [Sondertaste.control, .option, .shift, .command].filter { flags.contains($0.flagge) }
    }

    var text: String {
        switch self {
        case .doppel(let s): return "doppel:\(s.rawValue)"
        case .zusammen(let m): return "zusammen:\(m)"
        case .kombination(let t, let m): return "kombination:\(t):\(m)"
        }
    }

    init?(text: String) {
        let teile = text.split(separator: ":").map(String.init)
        if teile.count == 2, teile[0] == "doppel", let s = Sondertaste(rawValue: teile[1]) {
            self = .doppel(s)
        } else if teile.count == 2, teile[0] == "zusammen", let m = UInt(teile[1]) {
            self = .zusammen(sonder: m)
        } else if teile.count == 3, teile[0] == "kombination", let t = UInt16(teile[1]), let m = UInt(teile[2]) {
            self = .kombination(taste: t, sonder: m)
        } else {
            return nil
        }
    }

    var erlaubt: Bool {
        switch self {
        case .doppel: return true
        case .zusammen(let m):
            let f = NSEvent.ModifierFlags(rawValue: m)
            return f.subtracting(Self.sonderMaske).isEmpty && Self.sondertasten(f).count >= 2
        case .kombination(let t, let m):
            let f = NSEvent.ModifierFlags(rawValue: m).intersection(Self.sonderMaske)
            return !f.intersection([.command, .control, .option]).isEmpty && Sondertaste.zuCode(t) == nil && t != 63 && t != 57
        }
    }

    @MainActor
    var anzeige: String {
        switch self {
        case .doppel(let s): return "\(s.zeichen) \(s.zeichen)"
        case .zusammen(let m): return Self.sondertasten(NSEvent.ModifierFlags(rawValue: m)).map(\.zeichen).joined()
        case .kombination(let t, let m):
            return Self.sondertasten(NSEvent.ModifierFlags(rawValue: m)).map(\.zeichen).joined() + Self.tastenName(t)
        }
    }

    @MainActor
    var inWorten: String {
        switch self {
        case .doppel(let s): return L("%@ twice", s.name)
        case .zusammen: return L("%@ together", anzeige)
        case .kombination: return anzeige
        }
    }

    var carbonSonder: UInt32 {
        guard case .kombination(_, let m) = self else { return 0 }
        let f = NSEvent.ModifierFlags(rawValue: m)
        var c: UInt32 = 0
        if f.contains(.command) { c |= UInt32(cmdKey) }
        if f.contains(.control) { c |= UInt32(controlKey) }
        if f.contains(.option) { c |= UInt32(optionKey) }
        if f.contains(.shift) { c |= UInt32(shiftKey) }
        return c
    }

    @MainActor
    static func tastenName(_ code: UInt16) -> String {
        let fest: [UInt16: String] = [36: "↩", 76: "⌤", 48: "⇥", 49: L("Space"), 51: "⌫", 53: "⎋", 117: "⌦", 123: "←", 124: "→", 125: "↓", 126: "↑",
                                      115: "↖", 119: "↘", 116: "⇞", 121: "⇟", 122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
                                      98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"]
        if let f = fest[code] { return f }
        guard let quelle = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let zeiger = TISGetInputSourceProperty(quelle, kTISPropertyUnicodeKeyLayoutData) else { return L("Key %@", String(code)) }
        let daten = Unmanaged<CFData>.fromOpaque(zeiger).takeUnretainedValue() as Data
        var zustand: UInt32 = 0
        var laenge = 0
        var zeichen = [UniChar](repeating: 0, count: 4)
        let status = daten.withUnsafeBytes { roh -> OSStatus in
            guard let basis = roh.baseAddress else { return -1 }
            return UCKeyTranslate(basis.assumingMemoryBound(to: UCKeyboardLayout.self), code, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                  OptionBits(kUCKeyTranslateNoDeadKeysBit), &zustand, 4, &laenge, &zeichen)
        }
        guard status == noErr, laenge > 0 else { return L("Key %@", String(code)) }
        return String(utf16CodeUnits: zeichen, count: laenge).uppercased()
    }
}
