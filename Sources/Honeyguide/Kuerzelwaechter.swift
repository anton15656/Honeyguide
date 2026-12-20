import AppKit
import Carbon.HIToolbox

@MainActor
final class Kuerzelwaechter {
    private var aktionen: [Einstellungen.Aufgabe: (TimeInterval?) -> Void] = [:]
    private var doppel: [(Einstellungen.Aufgabe, DoppelTipp)] = []
    private var zusammen: [(Einstellungen.Aufgabe, ZusammenTipp)] = []
    private var monitore: [Any] = []
    private var hotkeys: [EventHotKeyRef] = []
    private var hotkeyAufgabe: [UInt32: Einstellungen.Aufgabe] = [:]
    private(set) var abgelehnt: [Einstellungen.Aufgabe: OSStatus] = [:]

    private static weak var aktiv: Kuerzelwaechter?
    private static var verteiler: EventHandlerRef?
    private static let signatur: OSType = 0x4342_6479

    func beim(_ a: Einstellungen.Aufgabe, _ aktion: @escaping (TimeInterval?) -> Void) { aktionen[a] = aktion }

    func starten() {
        beenden()
        Self.aktiv = self
        for a in Einstellungen.Aufgabe.allCases {
            switch Einstellungen.kuerzel(a) {
            case .doppel(let s):
                doppel.append((a, DoppelTipp(s)))
            case .zusammen(let m):
                zusammen.append((a, ZusammenTipp(NSEvent.ModifierFlags(rawValue: m))))
            case .kombination(let taste, _):
                let k = Einstellungen.kuerzel(a)
                Self.verteilerEinrichten()
                let nummer = UInt32(hotkeyAufgabe.count + 1)
                var ref: EventHotKeyRef?
                let status = RegisterEventHotKey(UInt32(taste), k.carbonSonder, EventHotKeyID(signature: Self.signatur, id: nummer),
                                                 GetApplicationEventTarget(), 0, &ref)
                if status == noErr, let ref {
                    hotkeys.append(ref)
                    hotkeyAufgabe[nummer] = a
                } else {
                    abgelehnt[a] = status
                }
            }
        }
        guard !doppel.isEmpty || !zusammen.isEmpty else { return }
        let arten: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: arten, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.verarbeite(e) }
        }) {
            monitore.append(global)
        }
        if let lokal = NSEvent.addLocalMonitorForEvents(matching: arten, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.verarbeite(e) }
            return e
        }) {
            monitore.append(lokal)
        }
    }

    func beenden() {
        for m in monitore { NSEvent.removeMonitor(m) }
        monitore.removeAll()
        for h in hotkeys { UnregisterEventHotKey(h) }
        hotkeys.removeAll()
        hotkeyAufgabe.removeAll()
        abgelehnt.removeAll()
        doppel.removeAll()
        zusammen.removeAll()
    }

    private func verarbeite(_ e: NSEvent) {
        let sonderwechsel = e.type == .flagsChanged
        let code: UInt16 = sonderwechsel || e.type == .keyDown ? e.keyCode : 0
        for i in doppel.indices {
            if doppel[i].1.verarbeite(sonderwechsel: sonderwechsel, code: code, sonder: e.modifierFlags, zeit: e.timestamp) {
                aktionen[doppel[i].0]?(e.timestamp)
            }
        }
        for i in zusammen.indices {
            if let dauer = zusammen[i].1.verarbeite(sonderwechsel: sonderwechsel, sonder: e.modifierFlags, zeit: e.timestamp),
               Self.nichtsAnderes(seit: dauer + (ProcessInfo.processInfo.systemUptime - e.timestamp)) {
                aktionen[zusammen[i].0]?(e.timestamp)
            }
        }
    }

    nonisolated(unsafe) static var letzteAndereEingabe: () -> TimeInterval = {
        [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
            .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? .infinity
    }

    static func nichtsAnderes(seit dauer: TimeInterval) -> Bool { letzteAndereEingabe() > dauer }

    private func hotkey(_ nummer: UInt32) {
        guard let a = hotkeyAufgabe[nummer] else { return }
        for i in zusammen.indices { zusammen[i].1.stoeren() }
        aktionen[a]?(nil)
    }

    private static func verteilerEinrichten() {
        guard verteiler == nil else { return }
        var art = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, ereignis, _ -> OSStatus in
            var id = EventHotKeyID()
            let status = GetEventParameter(ereignis, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr else { return status }
            MainActor.assumeIsolated {
                guard id.signature == Kuerzelwaechter.signatur else { return }
                Kuerzelwaechter.aktiv?.hotkey(id.id)
            }
            return noErr
        }, 1, &art, nil, &verteiler)
    }
}
