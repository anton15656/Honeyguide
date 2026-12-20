import AppKit

@MainActor
enum Ausblenden {
    private(set) static var aktiv = false
    private static var wartend: [ObjectIdentifier: NSWindow] = [:]
    static var beimWechsel: ((Bool) -> Void)?

    static func umschalten() { aktiv ? einblenden() : ausblenden() }

    static func ausblenden() {
        guard !aktiv else { return }
        beobachten()
        aktiv = true
        NSApp.hide(nil)
        beimWechsel?(true)
    }

    private static var beobachter: Any?
    private static func beobachten() {
        guard beobachter == nil else { return }
        beobachter = NotificationCenter.default.addObserver(forName: NSApplication.didUnhideNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { vonSelbstWieder() }
        }
    }

    static func einblenden() {
        guard aktiv else { return }
        aktiv = false
        NSApp.unhide(nil)
        let fenster = Array(wartend.values)
        wartend = [:]
        for f in fenster { f.orderFrontRegardless() }
        beimWechsel?(false)
    }

    private static func vonSelbstWieder() {
        guard aktiv, !NSApp.isHidden else { return }
        einblenden()
    }

    static func darfZeigen(_ w: NSWindow) -> Bool {
        guard aktiv else { return true }
        wartend[ObjectIdentifier(w)] = w
        return false
    }

    static func geht(_ w: NSWindow) { wartend[ObjectIdentifier(w)] = nil }

}

class Ebene: NSPanel {
    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        if place == .out { Ausblenden.geht(self) } else if !Ausblenden.darfZeigen(self) { return }
        super.order(place, relativeTo: otherWin)
    }

    override func orderFrontRegardless() {
        guard Ausblenden.darfZeigen(self) else { return }
        super.orderFrontRegardless()
    }
}

final class Ebenenfenster: NSWindow {
    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        if place == .out { Ausblenden.geht(self) } else if !Ausblenden.darfZeigen(self) { return }
        super.order(place, relativeTo: otherWin)
    }

    override func orderFrontRegardless() {
        guard Ausblenden.darfZeigen(self) else { return }
        super.orderFrontRegardless()
    }
}
