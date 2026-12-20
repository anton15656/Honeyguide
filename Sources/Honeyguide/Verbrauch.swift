import Foundation

enum Verbrauch {
    struct Summe: Equatable, Sendable {
        var aufrufe = 0
        var gesamt = 0
        var eigen = 0
        var mehr: Int { max(0, gesamt - eigen) }
    }

    static func geschaetzteToken(_ text: String) -> Int { (text.count + 3) / 4 }

    static func ohneStift(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).filter { zeile in
            let z = zeile.trimmingCharacters(in: .whitespaces)
            return !z.hasPrefix("✎") && !z.uppercased().hasPrefix("BRAUCHE:")
        }.joined(separator: "\n")
    }

    static func zaehlen(seit: Date, protokoll: URL, journal: URL) -> Summe {
        var s = Summe()
        let zeitLeser = ISO8601DateFormatter()
        func zeilen(_ datei: URL) -> [[String: Any]] {
            guard let text = try? String(contentsOf: datei, encoding: .utf8) else { return [] }
            return text.split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        }
        func gilt(_ z: [String: Any]) -> Bool {
            guard let t = z["zeit"] as? String, let d = zeitLeser.date(from: t) else { return false }
            return d >= seit
        }
        let fm = FileManager.default

        var fragen: [String: [String: Any]] = [:]
        for datei in (try? fm.contentsOfDirectory(at: protokoll, includingPropertiesForKeys: nil)) ?? [] where datei.pathExtension == "jsonl" {
            for z in zeilen(datei) where z["art"] as? String == "frage" && gilt(z) {
                let schluessel = "\(z["frage"] ?? "")|\(z["erste_stuecke"].map { "\($0)" } ?? "")"
                let alt = fragen[schluessel]
                if alt == nil || (z["aufrufe"] as? Int ?? 0) >= (alt?["aufrufe"] as? Int ?? 0) { fragen[schluessel] = z }
            }
        }
        for z in fragen.values {
            s.aufrufe += z["aufrufe"] as? Int ?? 1
            s.gesamt += (z["eingabe_token"] as? Int ?? 0) + (z["ausgabe_token"] as? Int ?? 0)
            s.eigen += geschaetzteToken(z["frage"] as? String ?? "") + geschaetzteToken(ohneStift(z["antwort"] as? String ?? ""))
        }

        for ordner in (try? fm.contentsOfDirectory(at: journal, includingPropertiesForKeys: nil)) ?? [] {
            for z in zeilen(ordner.appendingPathComponent("journal.jsonl")) where gilt(z) {
                switch z["art"] as? String {
                case "schritt":
                    s.aufrufe += z["aufrufe"] as? Int ?? 1
                    s.gesamt += (z["eingabe_token"] as? Int ?? 0) + (z["ausgabe_token"] as? Int ?? 0)
                    s.eigen += geschaetzteToken(z["satz"] as? String ?? "") + geschaetzteToken(z["woran"] as? String ?? "")
                case "vorhaben":
                    s.eigen += geschaetzteToken(z["ziel"] as? String ?? "")
                case "gesagt":
                    s.eigen += geschaetzteToken(z["text"] as? String ?? "")
                default:
                    break
                }
            }
        }
        return s
    }
}
