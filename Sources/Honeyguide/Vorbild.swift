import AppKit
import ImageIO
import UniformTypeIdentifiers

@MainActor
enum Vorbild {
    static let kante = 1024

    private static var nurBilder: [NSPasteboard.ReadingOptionKey: Any] {
        [.urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier]]
    }

    static func hatBild(_ ablage: NSPasteboard, auchMitText: Bool = true) -> Bool {
        if ablage.canReadObject(forClasses: [NSURL.self], options: nurBilder) { return true }
        guard ablage.canReadItem(withDataConformingToTypes: [UTType.image.identifier]) else { return false }
        return auchMitText || ablage.string(forType: .string) == nil
    }

    static func lesen(_ ablage: NSPasteboard) -> (jpeg: Data, name: String)? {
        if let url = (ablage.readObjects(forClasses: [NSURL.self], options: nurBilder) as? [URL])?.first {
            return laden(url)
        }
        guard let bild = NSImage(pasteboard: ablage), let cg = bild.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let klein = Bildhelfer.aufKante(cg, kante), let jpeg = Lupe.jpeg(klein, qualitaet: 0.85) else { return nil }
        return (jpeg, L("pasted image"))
    }

    static func laden(_ url: URL) -> (jpeg: Data, name: String)? {
        guard let quelle = CGImageSourceCreateWithURL(url as CFURL, nil),
              let bild = CGImageSourceCreateThumbnailAtIndex(quelle, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: kante,
              ] as CFDictionary),
              let jpeg = Lupe.jpeg(bild, qualitaet: 0.85) else { return nil }
        return (jpeg, url.lastPathComponent)
    }
}

final class Feldeditor: NSTextView {
    var beimBild: ((NSPasteboard) -> Bool)?

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { super.acceptableDragTypes + [.fileURL, .tiff, .png] }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        Vorbild.hatBild(sender.draggingPasteboard) ? .copy : super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        Vorbild.hatBild(sender.draggingPasteboard) ? .copy : super.draggingUpdated(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if Vorbild.hatBild(sender.draggingPasteboard), let beimBild { return beimBild(sender.draggingPasteboard) }
        return super.performDragOperation(sender)
    }
}

final class Ablagehintergrund: NSVisualEffectView {
    var beimBild: ((NSPasteboard) -> Bool)?

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        Vorbild.hatBild(sender.draggingPasteboard) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard Vorbild.hatBild(sender.draggingPasteboard), let beimBild else { return false }
        return beimBild(sender.draggingPasteboard)
    }
}
