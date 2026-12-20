import Foundation

enum Wiederfinden {
    static func anker(_ anker: String, alt: Aufnahme, neu: Aufnahme, nurVerschoben: Bool) -> String? {
        if anker.hasPrefix("c") { return anker }
        var kern = anker, rest = ""
        if let auf = anker.firstIndex(of: "\"") {
            kern = String(anker[..<auf])
            rest = String(anker[auf...])
        }
        let gleicheGroesse = abs(alt.fensterRahmen.width - neu.fensterRahmen.width) < 1 && abs(alt.fensterRahmen.height - neu.fensterRahmen.height) < 1
        if kern.hasPrefix("@") { return nurVerschoben && gleicheGroesse ? anker : nil }
        guard let s = alt.stelle(kern) else { return nil }
        let dx = neu.fensterRahmen.minX - alt.fensterRahmen.minX, dy = neu.fensterRahmen.minY - alt.fensterRahmen.minY
        let erwartet = CGPoint(x: s.rahmen.midX + dx, y: s.rahmen.midY + dy)
        func weg(_ k: Stelle) -> CGFloat { hypot(k.rahmen.midX - erwartet.x, k.rahmen.midY - erwartet.y) }
        let liste = kern.hasPrefix("e") ? neu.elemente : neu.textzeilen
        let name = s.name.trimmingCharacters(in: .whitespaces)
        var kandidaten: [Stelle]
        if name.isEmpty {
            kandidaten = liste.filter { $0.art == s.art && abs($0.rahmen.width - s.rahmen.width) < 3 && abs($0.rahmen.height - s.rahmen.height) < 3 && weg($0) < 6 }
        } else if kern.hasPrefix("e") {
            kandidaten = liste.filter { $0.art == s.art && $0.name == s.name }
        } else {
            kandidaten = liste.filter { $0.name == s.name || Sehen.aehnlich($0.name, s.name) > 0.9 }
        }
        if nurVerschoben && gleicheGroesse { kandidaten = kandidaten.filter { weg($0) < 30 } }
        guard let beste = kandidaten.min(by: { weg($0) < weg($1) }) else { return nil }
        return beste.nummer + rest
    }

    static func befehl(_ b: StiftBefehl, alt: Aufnahme, neu: Aufnahme, nurVerschoben: Bool) -> StiftBefehl? {
        var n = b
        n.anker = []
        for a in b.anker {
            guard let neuer = anker(a, alt: alt, neu: neu, nurVerschoben: nurVerschoben) else { return nil }
            n.anker.append(neuer)
        }
        return n
    }
}
