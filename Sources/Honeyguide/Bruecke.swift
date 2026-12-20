import Foundation
import Security

struct VSCodeLage: Codable, Sendable {
    struct Datei: Codable, Sendable {
        let pfad: String
        let name: String
        let relativ: String
        let sprache: String
        let zeilenzahl: Int
        let ungespeichert: Bool
        let sichtbar: [[Int]]
        let auswahl: Auswahl?
        let cursor: Int
        let zeilen: [Zeile]
        var tabs: Int? = nil
    }
    struct Auswahl: Codable, Sendable {
        let von: Int
        let bis: Int
        let text: String
    }
    struct Zeile: Codable, Sendable {
        let nr: Int
        let text: String
    }
    struct Problem: Codable, Sendable {
        let zeile: Int
        let spalte: Int
        let schwere: String
        let text: String
        let quelle: String?
    }
    struct Befehl: Codable, Sendable {
        let befehl: String
        let ordner: String?
        let terminal: String
        let exitCode: Int?
        let fertig: Bool
        let ausgabe: String
    }
    let ordner: String?
    let datei: Datei?
    let probleme: [Problem]
    let terminal: [Befehl]
    let offeneDateien: [String]
}

@MainActor
final class Bruecke {
    private final class Gegenstelle {
        let fd: Int32
        var quelle: DispatchSourceRead?
        var puffer = Data()
        var angemeldet = false
        var ordner: String?
        var fokus = false
        var fokusZeit = Date.distantPast
        init(fd: Int32) { self.fd = fd }
    }

    private let sockelPfad: String
    private let schluessel: String
    private var serverFD: Int32 = -1
    private var annahme: DispatchSourceRead?
    private var gegenstellen: [Int32: Gegenstelle] = [:]
    private var zuletztBenutzt: Gegenstelle?
    private var naechsteNummer = 1
    private var wartend: [Int: (Data?) -> Void] = [:]
    private(set) var fehler: String?
    var beiAenderung: ((String, String?) -> Void)?

    var anzahlFenster: Int { gegenstellen.values.filter(\.angemeldet).count }
    var istVerbunden: Bool { anzahlFenster > 0 }

    init() {
        let ordner = AppOrdner.basis
        sockelPfad = ordner.appendingPathComponent("bruecke.sock").path
        schluessel = Self.schluesselLadenOderErzeugen(ordner.appendingPathComponent("bruecke-schluessel"))
    }

    func starten() {
        guard serverFD < 0 else { return }
        unlink(sockelPfad)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { fehler = "socket: \(errno)"; return }
        var adresse = sockaddr_un()
        adresse.sun_family = sa_family_t(AF_UNIX)
        let pfadBytes = Array(sockelPfad.utf8)
        guard pfadBytes.count < MemoryLayout.size(ofValue: adresse.sun_path) else { fehler = "Pfad zu lang"; close(fd); return }
        withUnsafeMutableBytes(of: &adresse.sun_path) { ziel in
            ziel.copyBytes(from: pfadBytes)
            ziel[pfadBytes.count] = 0
        }
        adresse.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let gebunden = withUnsafePointer(to: &adresse) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard gebunden == 0 else { fehler = "bind: \(errno)"; close(fd); return }
        chmod(sockelPfad, 0o600)
        guard listen(fd, 8) == 0 else { fehler = "listen: \(errno)"; close(fd); return }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        serverFD = fd
        let quelle = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        quelle.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.annehmen() }
        }
        quelle.resume()
        annahme = quelle
    }

    func lesen(fensterTitel: String?) async -> VSCodeLage? {
        guard let gegenstelle = auswahl(fensterTitel) else { return nil }
        zuletztBenutzt = gegenstelle
        guard let antwort = await anfrage(["art": "lesen"], an: gegenstelle, frist: .milliseconds(600)) else { return nil }
        struct Antwort: Decodable { let lage: VSCodeLage? }
        return (try? JSONDecoder().decode(Antwort.self, from: antwort))?.lage
    }

    func markieren(pfad: String, zeile: Int) async -> Bool {
        guard let gegenstelle = zuletztBenutzt ?? auswahl(nil),
              let antwort = await anfrage(["art": "markieren", "pfad": pfad, "zeile": zeile], an: gegenstelle, frist: .seconds(1)),
              let inhalt = try? JSONSerialization.jsonObject(with: antwort) as? [String: Any] else { return false }
        return inhalt["ok"] as? Bool == true
    }

    func zeigen(pfad: String, von: Int, bis: Int) async -> Bool {
        guard let gegenstelle = zuletztBenutzt ?? auswahl(nil),
              let antwort = await anfrage(["art": "zeigen", "pfad": pfad, "von": von, "bis": bis], an: gegenstelle, frist: .seconds(1)),
              let inhalt = try? JSONSerialization.jsonObject(with: antwort) as? [String: Any] else { return false }
        return inhalt["ok"] as? Bool == true
    }

    func imEditorZeichnen(_ auftrag: [String: Any]) async -> Bool {
        var a = auftrag
        a["art"] = "stift"
        guard let gegenstelle = zuletztBenutzt ?? auswahl(nil),
              let antwort = await anfrage(a, an: gegenstelle, frist: .seconds(1)),
              let inhalt = try? JSONSerialization.jsonObject(with: antwort) as? [String: Any] else { return false }
        return inhalt["ok"] as? Bool == true
    }

    func imEditorWegraeumen() {
        for gegenstelle in gegenstellen.values where gegenstelle.angemeldet {
            senden(["art": "stiftweg"], an: gegenstelle)
        }
    }

    func entmarkieren() {
        for gegenstelle in gegenstellen.values where gegenstelle.angemeldet {
            senden(["art": "entmarkieren"], an: gegenstelle)
        }
    }

    private func auswahl(_ fensterTitel: String?) -> Gegenstelle? {
        let alle = gegenstellen.values.filter(\.angemeldet)
        if alle.count <= 1 { return alle.first }
        if let fensterTitel,
           let passend = alle.first(where: { g in
               let ordner = g.ordner?.trimmingCharacters(in: .whitespaces) ?? ""
               return !ordner.isEmpty && fensterTitel.contains(ordner)
           }) {
            return passend
        }
        return alle.max { $0.fokusZeit < $1.fokusZeit }
    }

    private func annehmen() {
        while true {
            let fd = accept(serverFD, nil, nil)
            guard fd >= 0 else { return }
            var ein: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &ein, socklen_t(MemoryLayout<Int32>.size))
            let gegenstelle = Gegenstelle(fd: fd)
            let quelle = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
            quelle.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.lesenVon(fd) }
            }
            quelle.setCancelHandler { close(fd) }
            gegenstelle.quelle = quelle
            gegenstellen[fd] = gegenstelle
            quelle.resume()
        }
    }

    private func lesenVon(_ fd: Int32) {
        guard let gegenstelle = gegenstellen[fd] else { return }
        var puffer = [UInt8](repeating: 0, count: 65_536)
        let anzahl = read(fd, &puffer, puffer.count)
        guard anzahl > 0 else { trennen(gegenstelle); return }
        gegenstelle.puffer.append(contentsOf: puffer[0..<anzahl])
        while let ende = gegenstelle.puffer.firstIndex(of: 0x0A) {
            let zeile = gegenstelle.puffer[gegenstelle.puffer.startIndex..<ende]
            gegenstelle.puffer.removeSubrange(gegenstelle.puffer.startIndex...ende)
            verarbeiten(Data(zeile), von: gegenstelle)
        }
        if gegenstelle.puffer.count > 8_000_000 { trennen(gegenstelle) }
    }

    private func verarbeiten(_ zeile: Data, von gegenstelle: Gegenstelle) {
        guard let inhalt = try? JSONSerialization.jsonObject(with: zeile) as? [String: Any] else { return }
        if !gegenstelle.angemeldet {
            guard inhalt["art"] as? String == "hallo", inhalt["schluessel"] as? String == schluessel else {
                trennen(gegenstelle)
                return
            }
            gegenstelle.angemeldet = true
            gegenstelle.ordner = inhalt["ordner"] as? String
            gegenstelle.fokus = inhalt["fokus"] as? Bool ?? false
            if gegenstelle.fokus { gegenstelle.fokusZeit = Date() }
            beiAenderung?("angemeldet", gegenstelle.ordner)
            return
        }
        if let nummer = inhalt["id"] as? Int, let antwort = wartend.removeValue(forKey: nummer) {
            antwort(zeile)
            return
        }
        if inhalt["art"] as? String == "zustand" {
            gegenstelle.fokus = inhalt["fokus"] as? Bool ?? false
            if gegenstelle.fokus { gegenstelle.fokusZeit = Date() }
            if let ordner = inhalt["ordner"] as? String { gegenstelle.ordner = ordner }
        }
    }

    private func trennen(_ gegenstelle: Gegenstelle) {
        if gegenstelle.angemeldet { beiAenderung?("abgemeldet", gegenstelle.ordner) }
        gegenstelle.quelle?.cancel()
        gegenstellen.removeValue(forKey: gegenstelle.fd)
        if zuletztBenutzt === gegenstelle { zuletztBenutzt = nil }
    }

    private func anfrage(_ auftrag: [String: Any], an gegenstelle: Gegenstelle, frist: Duration) async -> Data? {
        let nummer = naechsteNummer
        naechsteNummer += 1
        var mitNummer = auftrag
        mitNummer["id"] = nummer
        return await withCheckedContinuation { (fortsetzung: CheckedContinuation<Data?, Never>) in
            wartend[nummer] = { fortsetzung.resume(returning: $0) }
            guard senden(mitNummer, an: gegenstelle) else {
                wartend.removeValue(forKey: nummer)?(nil)
                return
            }
            Task {
                try? await Task.sleep(for: frist)
                self.wartend.removeValue(forKey: nummer)?(nil)
            }
        }
    }

    @discardableResult
    private func senden(_ auftrag: [String: Any], an gegenstelle: Gegenstelle) -> Bool {
        guard var daten = try? JSONSerialization.data(withJSONObject: auftrag) else { return false }
        daten.append(0x0A)
        let geschrieben = daten.withUnsafeBytes { write(gegenstelle.fd, $0.baseAddress, $0.count) }
        return geschrieben == daten.count
    }

    private static func schluesselLadenOderErzeugen(_ datei: URL) -> String {
        if let vorhanden = try? String(contentsOf: datei, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
           vorhanden.count >= 32 {
            return vorhanden
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let neu = bytes.map { String(format: "%02x", $0) }.joined()
        FileManager.default.createFile(atPath: datei.path, contents: Data(neu.utf8), attributes: [.posixPermissions: 0o600])
        return neu
    }
}
