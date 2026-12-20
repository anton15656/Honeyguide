import Foundation

enum AppOrdner {
    static var basis: URL {
        let ordner = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Honeyguide", isDirectory: true)
        anlegen(ordner)
        return ordner
    }

    static var protokoll: URL {
        let ordner = basis.appendingPathComponent("protokoll", isDirectory: true)
        anlegen(ordner)
        return ordner
    }

    static var journal: URL {
        let ordner = basis.appendingPathComponent("journal", isDirectory: true)
        anlegen(ordner)
        return ordner
    }

    static var claudeArbeitsordner: URL {
        let ordner = FileManager.default.temporaryDirectory.appendingPathComponent("Honeyguide-claude", isDirectory: true)
        anlegen(ordner)
        return ordner
    }

    private static func anlegen(_ ordner: URL) {
        try? FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: ordner.path)
    }
}
