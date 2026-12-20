import Foundation

@MainActor
final class Protokoll {
    private let tag: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    func schreiben(_ eintrag: [String: Any]) {
        var e = eintrag
        e["zeit"] = ISO8601DateFormatter().string(from: Date())
        guard var daten = try? JSONSerialization.data(withJSONObject: e, options: [.sortedKeys, .withoutEscapingSlashes]) else { return }
        daten.append(0x0A)
        let datei = AppOrdner.protokoll.appendingPathComponent("\(tag.string(from: Date())).jsonl")
        if let griff = try? FileHandle(forWritingTo: datei) {
            defer { try? griff.close() }
            _ = try? griff.seekToEnd()
            try? griff.write(contentsOf: daten)
        } else {
            FileManager.default.createFile(atPath: datei.path, contents: daten, attributes: [.posixPermissions: 0o600])
        }
    }
}
