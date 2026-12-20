import AppKit

@main
struct Start {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        _ = Sprachwahl.beimStart
        let steuerung = AppSteuerung()
        app.delegate = steuerung
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(steuerung) { app.run() }
    }
}
