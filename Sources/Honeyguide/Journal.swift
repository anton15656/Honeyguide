import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

@MainActor
final class Journal {
    let ordner: URL
    private let datei: URL

    init(ziel: String, programm: String, in basis: URL = AppOrdner.journal) {
        let name = DateFormatter()
        name.locale = Locale(identifier: "en_US_POSIX")
        name.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        ordner = basis.appendingPathComponent(name.string(from: Date()), isDirectory: true)
        try? FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        datei = ordner.appendingPathComponent("journal.jsonl")
        schreiben(["art": "vorhaben", "ziel": ziel, "programm": programm])
    }

    func schreiben(_ eintrag: [String: Any]) {
        var e = eintrag
        e["zeit"] = ISO8601DateFormatter().string(from: Date())
        guard JSONSerialization.isValidJSONObject(e),
              var daten = try? JSONSerialization.data(withJSONObject: e, options: [.sortedKeys, .withoutEscapingSlashes]) else { return }
        daten.append(0x0A)
        if let griff = try? FileHandle(forWritingTo: datei) {
            defer { try? griff.close() }
            _ = try? griff.seekToEnd()
            try? griff.write(contentsOf: daten)
        } else {
            FileManager.default.createFile(atPath: datei.path, contents: daten, attributes: [.posixPermissions: 0o600])
        }
    }

    func fleck(_ bild: CGImage, nr: Int) -> String? {
        let ziel = ordner.appendingPathComponent("flecken", isDirectory: true)
        try? FileManager.default.createDirectory(at: ziel, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let name = String(format: "flecken/%03d.png", nr)
        guard let z = CGImageDestinationCreateWithURL(ordner.appendingPathComponent(name) as CFURL, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(z, bild, nil)
        return CGImageDestinationFinalize(z) ? name : nil
    }
}
