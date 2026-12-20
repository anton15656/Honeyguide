import AppKit
import ApplicationServices

struct Feldstand: @unchecked Sendable {
    var feld: AXUIElement?
    var text: String?
    var passwort = false
    var rolle: String?
    var dauer = 0.0

    var lesbar: Bool { text != nil }

    func gleichesFeld(wie anderer: Feldstand?) -> Bool {
        guard let a = feld, let b = anderer?.feld else { return false }
        return CFEqual(a, b)
    }
}

enum Feldzeuge {
    static let frist: Float = 0.25

    nonisolated static func lesen(pid: pid_t) -> Feldstand {
        let start = Date()
        var s = Feldstand()
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, frist)
        if let f = wert(app, kAXFocusedUIElementAttribute), CFGetTypeID(f) == AXUIElementGetTypeID() {
            let feld = f as! AXUIElement
            AXUIElementSetMessagingTimeout(feld, frist)
            s.feld = feld
            s.rolle = wert(feld, kAXRoleAttribute) as? String
            s.passwort = wert(feld, kAXSubroleAttribute) as? String == "AXSecureTextField"
            if !s.passwort { s.text = wert(feld, kAXValueAttribute) as? String }
        }
        s.dauer = Date().timeIntervalSince(start)
        return s
    }

    static func lesenImHintergrund(pid: pid_t) async -> Feldstand {
        await Task.detached(priority: .userInitiated) { lesen(pid: pid) }.value
    }

    static func zeugnis(_ jetzt: Feldstand, grund: Feldstand?, erwartet: String) -> Tippwaechter.Zeugnis {
        guard !jetzt.passwort, let text = jetzt.text else { return .nichts }
        if jetzt.gleichesFeld(wie: grund), let vorher = grund?.text {
            return Tippvergleich.zeugnis(vorher: vorher, jetzt: text, erwartet: erwartet)
        }
        return Tippvergleich.zeugnis(inhalt: text, erwartet: erwartet)
    }

    private nonisolated static func wert(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var w: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &w) == .success ? w : nil
    }
}
