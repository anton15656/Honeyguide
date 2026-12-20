import AppKit
import Observation
import SwiftUI

@MainActor
@Observable
final class ErklaerModell {
    var karten: [ErklaerKarte] = []
    var aktuell = 0
    var alle = false
    var nummeriert = true
    var schreibtNoch = false
    var wartetAufNaechsten = false
    var wartetAufKlick = false
    var breite: CGFloat = 480
    var hoeheGrenze: CGFloat = 700
    var inhaltHoehe: CGFloat = 0
    var kopiert: String?

    @ObservationIgnored var beimBlaettern: ((Int) -> Void)?
    @ObservationIgnored var beimWaehlen: ((Int) -> Void)?
    @ObservationIgnored var beimUmschalten: (() -> Void)?
    @ObservationIgnored var beiHoehe: ((CGFloat) -> Void)?

    var sichtbar: [ErklaerKarte] {
        if alle { return karten }
        return karten.indices.contains(aktuell) ? [karten[aktuell]] : []
    }
}

struct ErklaerAnsicht: View {
    let modell: ErklaerModell
    private let rand: CGFloat = 18
    private static let leiste: CGFloat = 76
    static var leisteHoehe: CGFloat { leiste }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if modell.karten.count > 1, !modell.alle {
                Fortschritt(modell: modell).padding(.bottom, 12)
            }
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(modell.sichtbar) { karte in
                        KarteAnsicht(karte: karte, innenBreite: modell.breite - 2 * rand, nummer: modell.nummeriert && modell.karten.count > 1,
                                     beimKlick: modell.alle ? { modell.beimWaehlen?(karte.id) } : nil)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { modell.inhaltHoehe = $0 }
                .id(modell.alle ? -1 : modell.aktuell)
            }
            .scrollIndicators(.automatic)
            .frame(height: min(ceil(modell.inhaltHoehe), max(120, modell.hoeheGrenze - (modell.karten.count > 1 ? Self.leiste : 0))))
            if modell.karten.count > 1 {
                Fussleiste(modell: modell).padding(.top, 12)
            }
        }
        .frame(width: modell.breite - 2 * rand, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { modell.beiHoehe?($0) }
        .frame(maxHeight: .infinity, alignment: .top)
        .environment(modell)
    }
}

struct ZettelAnsicht: View {
    let modell: ErklaerModell
    static let innen = EdgeInsets(top: 14, leading: 18, bottom: 14, trailing: 18)

    var body: some View {
        ErklaerAnsicht(modell: modell)
            .padding(Self.innen)
            .frame(width: modell.breite, alignment: .topLeading)
            .background(Aussehen.dynamisch { $0.grund }, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Aussehen.dynamisch { $0.rand }, lineWidth: Aussehen.palette.randBreite))
            .environment(modell)
    }

    static func hoehe(_ modell: ErklaerModell) -> CGFloat {
        let messung = NSHostingView(rootView: ErklaerStapel(modell: modell))
        messung.appearance = Aussehen.appearance
        let karten = ceil(messung.fittingSize.height)
        return karten + (modell.karten.count > 1 && !modell.alle ? ErklaerAnsicht.leisteHoehe : (modell.karten.count > 1 ? 38 : 0)) + innen.top + innen.bottom
    }
}

struct ErklaerStapel: View {
    let modell: ErklaerModell
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(modell.sichtbar) { karte in
                KarteAnsicht(karte: karte, innenBreite: modell.breite - 36, nummer: modell.nummeriert && modell.karten.count > 1, beimKlick: nil)
            }
        }
        .frame(width: modell.breite - 36, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .environment(modell)
    }
}

private struct Fortschritt: View {
    let modell: ErklaerModell

    var body: some View {
        HStack(spacing: 3) {
            ForEach(modell.karten) { karte in
                Button { modell.beimWaehlen?(karte.id) } label: {
                    Capsule()
                        .fill(farbe(karte))
                        .frame(height: 4)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Step %ld", karte.id + 1))
            }
        }
    }

    private func farbe(_ k: ErklaerKarte) -> Color {
        if k.id == modell.aktuell { return Aussehen.dynamisch { $0.stift(k.farbe) } }
        let staerke: CGFloat = k.id < modell.aktuell ? 0.34 : 0.13
        return Aussehen.dynamisch { $0.text.withAlphaComponent(staerke) }
    }
}

private struct Fussleiste: View {
    let modell: ErklaerModell

    var body: some View {
        HStack(spacing: 8) {
            if !modell.alle {
                Button { modell.beimBlaettern?(-1) } label: { Text("↑").frame(width: 14) }
                    .buttonStyle(FeldKnopf(betont: false))
                    .disabled(modell.aktuell == 0)
                    .accessibilityLabel(L("Back"))
                Button { modell.beimBlaettern?(1) } label: { Text(weiterText) }
                    .buttonStyle(FeldKnopf(betont: true))
                    .disabled(letzter && !modell.wartetAufKlick)
            }
            Text(stand)
                .font(Aussehen.font(.klein))
                .foregroundStyle(Aussehen.dynamisch { $0.text2 })
                .monospacedDigit()
            Spacer(minLength: 8)
            Button { modell.beimUmschalten?() } label: { Text(modell.alle ? L("Step by step") : L("Show all")) }
                .buttonStyle(FeldKnopf(betont: false))
        }
    }

    private var letzter: Bool { modell.aktuell >= modell.karten.count - 1 && !modell.schreibtNoch }
    private var weiterText: String {
        if modell.wartetAufNaechsten { return L("coming up …") }
        if letzter { return modell.wartetAufKlick ? L("It's open, next") : L("Done") }
        return L("↓ Next")
    }
    private var stand: String {
        if modell.alle { return L("%ld steps", modell.karten.count) + (modell.schreibtNoch ? " …" : "") }
        return L("Step %ld of %ld", modell.aktuell + 1, modell.karten.count) + (modell.schreibtNoch ? " …" : "")
    }
}

private struct FeldKnopf: ButtonStyle {
    let betont: Bool
    @Environment(\.isEnabled) private var aktiv

    func makeBody(configuration: Configuration) -> some View {
        let aktiv = self.aktiv, gedrueckt = configuration.isPressed, betont = self.betont
        return configuration.label
            .font(Aussehen.font(.hinweis, betont ? .semibold : .regular))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .foregroundStyle(Aussehen.dynamisch { aktiv ? $0.text : $0.text.withAlphaComponent(0.35) })
            .background(Aussehen.dynamisch { p in gedrueckt ? p.flaecheStark.withAlphaComponent(0.28) : (betont && aktiv ? p.flaecheStark : p.flaeche) },
                        in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
    }
}

private struct KarteAnsicht: View {
    let karte: ErklaerKarte
    let innenBreite: CGFloat
    let nummer: Bool
    let beimKlick: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            if karte.titel != nil || nummer {
                kopf
            }
            ForEach(karte.bloecke) { block in
                BlockAnsicht(block: block, karte: karte, breite: innenBreite)
            }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder private var kopf: some View {
        let inhalt = HStack(alignment: .firstTextBaseline, spacing: 8) {
            if nummer {
                Text("\(karte.id + 1)")
                    .font(Aussehen.font(.klein, .bold))
                    .monospacedDigit()
                    .foregroundStyle(Aussehen.dynamisch { $0.aufStift(karte.farbe) })
                    .frame(minWidth: 18, minHeight: 18)
                    .background(Aussehen.dynamisch { $0.stift(karte.farbe) }, in: Circle())
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 5 }
            }
            if let titel = karte.titel {
                Text(TextBauer.satz(titel, karte: karte, stil: .titel3, gewicht: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        if let beimKlick {
            Button(action: beimKlick) { inhalt.contentShape(Rectangle()) }.buttonStyle(.plain)
        } else {
            inhalt
        }
    }
}

private struct BlockAnsicht: View {
    let block: ErklaerBlock
    let karte: ErklaerKarte
    let breite: CGFloat

    var body: some View {
        switch block.art {
        case .ueberschrift(let t):
            Text(TextBauer.satz(t, karte: karte, stil: .ueberschrift, gewicht: .semibold, zweitrangig: true))
                .padding(.top, 3)
                .fixedSize(horizontal: false, vertical: true)
        case .absatz(let t):
            Satz(text: t, karte: karte)
        case .liste(let punkte):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(punkte.enumerated()), id: \.offset) { _, p in
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(p.marke)
                            .font(Aussehen.font(.text, .semibold))
                            .monospacedDigit()
                            .foregroundStyle(Aussehen.dynamisch { $0.stift(karte.farbe) })
                            .frame(minWidth: 12, alignment: .trailing)
                        Satz(text: p.text, karte: karte)
                    }
                }
            }
        case .tabelle(let kopf, let zeilen):
            TabelleAnsicht(kopf: kopf, zeilen: zeilen, karte: karte, breite: breite)
        case .code(let sprache, let text):
            CodeAnsicht(sprache: sprache, text: text)
        case .kasten(let art, let t):
            KastenAnsicht(art: art, text: t, karte: karte)
        }
    }
}

private struct Satz: View {
    let text: String
    let karte: ErklaerKarte

    var body: some View {
        Text(TextBauer.satz(text, karte: karte, stil: .text, gewicht: .regular))
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct TabelleAnsicht: View {
    let kopf: [String]
    let zeilen: [[String]]
    let karte: ErklaerKarte
    let breite: CGFloat

    var body: some View {
        let spalten = Erklaerung.spalten(kopf: kopf, zeilen: zeilen, verfuegbar: breite)
        VStack(alignment: .leading, spacing: 0) {
            reihe(kopf, spalten, kopfzeile: true)
                .background(Aussehen.dynamisch { $0.flaeche })
            ForEach(Array(zeilen.enumerated()), id: \.offset) { nr, zeile in
                reihe(zeile, spalten, kopfzeile: false)
                    .background(Aussehen.dynamisch { $0.flaeche.withAlphaComponent(nr % 2 == 1 ? 0.3 * $0.flaeche.alphaComponent : 0) })
                    .overlay(alignment: .top) { Rectangle().fill(Aussehen.dynamisch { $0.flaeche }).frame(height: 1) }
            }
        }
        .frame(width: spalten.reduce(0, +), alignment: .leading)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Aussehen.dynamisch { $0.rand }, lineWidth: 1))
    }

    private func reihe(_ zellen: [String], _ spalten: [CGFloat], kopfzeile: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(zellen.enumerated()), id: \.offset) { i, zelle in
                Text(TextBauer.satz(zelle, karte: karte, stil: .text, gewicht: kopfzeile ? .semibold : .regular))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Erklaerung.zellenRand)
                    .padding(.vertical, 6)
                    .frame(width: i < spalten.count ? spalten[i] : nil, alignment: .topLeading)
            }
        }
    }
}

private struct CodeAnsicht: View {
    let sprache: String
    let text: String
    @Environment(ErklaerModell.self) private var modell
    private var kopiert: Bool { modell.kopiert == text }

    var body: some View {
        Text(TextBauer.code(text))
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 12)
            .padding(.leading, 12)
            .padding(.trailing, 36)
            .frame(maxWidth: .infinity, alignment: .leading)
        .background(Aussehen.dynamisch { $0.codeGrund }, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Aussehen.dynamisch { $0.rand }, lineWidth: 1))
        .overlay(alignment: .topTrailing) {
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                modell.kopiert = text
            } label: {
                Image(systemName: kopiert ? "checkmark" : "doc.on.doc")
                    .font(Aussehen.font(.klein))
                    .foregroundStyle(Aussehen.dynamisch { $0.text2 })
                    .frame(width: 24, height: 22)
                    .background(Aussehen.dynamisch { $0.flaeche }, in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .padding(5)
            .accessibilityLabel(L("Copy code"))
        }
    }
}

private struct KastenAnsicht: View {
    let art: ErklaerBlock.Kastenart
    let text: String
    let karte: ErklaerKarte

    static func eigenschaften(_ art: ErklaerBlock.Kastenart) -> (name: String, symbol: String, farbe: String) {
        switch art {
        case .merke: return (L("Note"), "bookmark.fill", "blau")
        case .achtung: return (L("Caution"), "exclamationmark.triangle.fill", "rot")
        case .tipp: return (L("Tip"), "lightbulb.fill", "gruen")
        case .beispiel: return (L("Example"), "text.alignleft", "lila")
        }
    }

    var body: some View {
        let e = Self.eigenschaften(art)
        let farbe = Aussehen.dynamisch { $0.stift(e.farbe) }
        VStack(alignment: .leading, spacing: 4) {
            Label(e.name, systemImage: e.symbol)
                .font(Aussehen.font(.klein, .semibold))
                .foregroundStyle(farbe)
            Satz(text: text, karte: karte)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(farbe.opacity(0.11))
        .overlay(alignment: .leading) { Rectangle().fill(farbe).frame(width: 3) }
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

enum TextBauer {
    static func satz(_ text: String, karte: ErklaerKarte, stil: Aussehen.Stil, gewicht: Font.Weight, zweitrangig: Bool = false) -> AttributedString {
        var ganz = AttributedString()
        for stueck in Erklaerung.stuecke(text) {
            var t = AttributedString(stueck.text)
            t.font = Aussehen.font(stil, gewicht)
            t.foregroundColor = zweitrangig ? Aussehen.dynamisch { $0.text2 } : Aussehen.dynamisch { $0.text }
            switch stueck.art {
            case .normal:
                break
            case .fett:
                t.font = Aussehen.font(stil, .bold)
                t.foregroundColor = Aussehen.dynamisch { $0.text.withAlphaComponent(1) }
            case .farbig(let name):
                t.font = Aussehen.font(stil, .semibold)
                t.foregroundColor = Aussehen.dynamisch { $0.stift(name) }
            case .code:
                let inhalt = stueck.text.count <= 40
                    ? stueck.text.replacingOccurrences(of: " ", with: "\u{00A0}").replacingOccurrences(of: "/", with: "/\u{2060}").replacingOccurrences(of: "-", with: "-\u{2060}")
                    : stueck.text
                t = AttributedString("\u{2009}\(inhalt)\u{2009}")
                t.font = Aussehen.font(stil == .text ? .hinweis : stil, .medium, mono: true)
                if let farbe = stellenFarbe(stueck.text, karte: karte) {
                    t.foregroundColor = Aussehen.dynamisch { $0.stift(farbe) }
                    t.backgroundColor = Aussehen.dynamisch { $0.stift(farbe).withAlphaComponent(0.12) }
                } else {
                    t.foregroundColor = Aussehen.dynamisch { $0.text.withAlphaComponent(1) }
                    t.backgroundColor = Aussehen.dynamisch { $0.flaeche }
                }
            }
            ganz.append(t)
        }
        return ganz
    }

    private static func stellenFarbe(_ code: String, karte: ErklaerKarte) -> String? {
        if let f = karte.stellen[code] { return f ?? "orange" }
        for (stelle, f) in karte.stellen where stelle.count >= 2 && code.count >= 2 && (stelle.contains(code) || code.contains(stelle)) {
            return f ?? "orange"
        }
        return nil
    }

    static func code(_ text: String) -> AttributedString {
        var ganz = AttributedString()
        let zeilen = text.components(separatedBy: "\n")
        for (i, zeile) in zeilen.enumerated() {
            for (teil, art) in Erklaerung.einfaerben(zeile) {
                var t = AttributedString(teil)
                t.font = Aussehen.font(.hinweis, mono: true)
                t.foregroundColor = Aussehen.dynamisch { $0.code(art) }
                ganz.append(t)
            }
            if i < zeilen.count - 1 { ganz.append(AttributedString("\n")) }
        }
        return ganz
    }
}
