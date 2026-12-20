import AppKit
import ApplicationServices

@MainActor
final class PermissionGuide {
    enum Step: String { case accessibility, screenRecording }

    nonisolated static func step(accessibility: Bool, screenRecording: Bool) -> Step? {
        if !accessibility { return .accessibility }
        if !screenRecording { return .screenRecording }
        return nil
    }

    var log: (([String: Any]) -> Void)?
    var origin: (() -> NSRect?)?
    private(set) var step: Step?

    private var panel: Ebene?
    private var content: PermissionGuideView?
    private var ghost: Ebenenfenster?
    private var timer: Timer?
    private var startedAt = Date()
    private var stepStartedAt = Date()
    private var lastCheck = Date.distantPast
    private var lastSeen: Date?
    private var settingsWindow: NSRect?
    private var realList: NSRect?
    private var listLogged = false
    private var foundLogged = false
    private var fallbackShown = false
    private var animating = false
    private var dragging = false
    private var nextLoop = Date.distantPast
    private var finishing = false
    private var flownIn = false
    private var flyingUntil = Date.distantPast
    private var lastDark: Bool?

    var isRunning: Bool { step != nil }

    func start() {
        guard let next = Self.step(accessibility: AXIsProcessTrusted(), screenRecording: CGPreflightScreenCaptureAccess()) else {
            end(); return
        }
        if step == nil { startedAt = Date() }
        begin(next)
        if timer == nil {
            let t = Timer(timeInterval: 1.0 / 20, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    private func begin(_ next: Step) {
        step = next
        stepStartedAt = Date()
        lastSeen = nil
        settingsWindow = nil
        realList = nil
        listLogged = false
        foundLogged = false
        fallbackShown = false
        finishing = false
        nextLoop = Date().addingTimeInterval(0.6)
        log?(["art": "erlaubnis", "was": "schritt", "schritt": next.rawValue])
        openSettings()
        let view = content ?? makePanel()
        view.show(step: next, number: next == .accessibility ? 1 : 2, fallback: false)
        resizePanel()
    }

    private func openSettings() {
        guard let step else { return }
        let anchor = step == .accessibility ? "Privacy_Accessibility" : "Privacy_ScreenCapture"
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") { NSWorkspace.shared.open(url) }
    }

    private func granted(_ step: Step) -> Bool {
        step == .accessibility ? AXIsProcessTrusted() : CGPreflightScreenCaptureAccess()
    }

    private func finishStep() {
        guard let step, !finishing else { return }
        finishing = true
        log?(["art": "erlaubnis", "was": "erlaubt", "schritt": step.rawValue,
              "nach_s": (Date().timeIntervalSince(stepStartedAt) * 10).rounded() / 10,
              "gesamt_s": (Date().timeIntervalSince(startedAt) * 10).rounded() / 10])
        stopGhost()
        content?.showDone()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard let self, self.step == step else { return }
            if let next = Self.step(accessibility: AXIsProcessTrusted(), screenRecording: CGPreflightScreenCaptureAccess()) {
                self.begin(next)
            } else {
                self.end()
            }
        }
    }

    private func end() {
        timer?.invalidate()
        timer = nil
        step = nil
        stopGhost()
        if let panel, panel.isVisible {
            NSAnimationContext.runAnimationGroup({ c in
                c.duration = 0.25
                panel.animator().alphaValue = 0
            }, completionHandler: { MainActor.assumeIsolated { panel.orderOut(nil); panel.alphaValue = 1 } })
        }
    }

    private func closedByYou() {
        log?(["art": "erlaubnis", "was": "geschlossen", "schritt": step?.rawValue ?? ""])
        end()
    }

    private func tick() {
        guard let step, let panel else { return }
        let now = Date()
        if !finishing, now.timeIntervalSince(lastCheck) >= 0.5 {
            lastCheck = now
            if granted(step) { finishStep(); return }
        }
        if lastDark != Aussehen.dunkel { lastDark = Aussehen.dunkel; content?.paint() }

        let screens = NSScreen.screens.map { (frame: $0.frame, visible: $0.visibleFrame) }
        var goal: NSRect?
        if let w = Self.settingsWindowFrame() {
            if !foundLogged {
                foundLogged = true
                log?(["art": "erlaubnis", "was": "einstellungen_gefunden", "schritt": step.rawValue,
                      "nach_ms": Int(now.timeIntervalSince(stepStartedAt) * 1000)])
            }
            settingsWindow = w
            lastSeen = now
            if fallbackShown { fallbackShown = false; content?.show(step: step, number: step == .accessibility ? 1 : 2, fallback: false); resizePanel() }
            let visible = PermissionGuideLayout.screen(for: w, screens: screens)
            goal = PermissionGuideLayout.panelFrame(size: panel.frame.size, window: w, visible: visible)
        } else if now.timeIntervalSince(lastSeen ?? stepStartedAt) > 3 {
            settingsWindow = nil
            stopGhost()
            if !fallbackShown {
                fallbackShown = true
                log?(["art": "erlaubnis", "was": "ersatz", "schritt": step.rawValue])
                content?.show(step: step, number: step == .accessibility ? 1 : 2, fallback: true)
                resizePanel()
            }
            let visible = NSScreen.main?.visibleFrame ?? screens.first?.visible ?? .zero
            goal = NSRect(x: visible.midX - panel.frame.width / 2, y: visible.maxY - panel.frame.height - 24,
                          width: panel.frame.width, height: panel.frame.height)
        }

        let front = NSWorkspace.shared.frontmostApplication
        let ours = front == nil || front?.activationPolicy != .regular
            || front?.bundleIdentifier == Self.settingsID || front?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        if let goal, ours || fallbackShown {
            if !panel.isVisible { show(panel, at: goal) } else { place(goal) }
        } else if panel.isVisible, !ours {
            panel.orderOut(nil)
            stopGhost()
        }

        if panel.isVisible, !finishing, !animating, !dragging, settingsWindow != nil, now >= nextLoop { glide() }
    }

    private func place(_ frame: NSRect) {
        guard let panel, Date() >= flyingUntil, panel.frame.integral != frame.integral else { return }
        panel.setFrame(frame, display: true)
    }

    private func show(_ panel: Ebene, at goal: NSRect) {
        if !flownIn, let from = origin?(), !Aussehen.bewegungReduzieren {
            flownIn = true
            flyingUntil = Date().addingTimeInterval(0.55)
            panel.setFrame(NSRect(x: from.midX - goal.width / 2, y: from.minY - goal.height, width: goal.width, height: goal.height), display: false)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { c in
                c.duration = 0.5
                c.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(goal, display: true)
                panel.animator().alphaValue = 1
            }
        } else {
            flownIn = true
            panel.setFrame(goal, display: true)
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        }
    }

    private func makePanel() -> PermissionGuideView {
        let p = Ebene(contentRect: NSRect(x: 0, y: 0, width: PermissionGuideView.width, height: 120),
                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.isReleasedWhenClosed = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.appearance = Aussehen.appearance
        let v = PermissionGuideView()
        v.onClose = { [weak self] in self?.closedByYou() }
        v.onOpenSettings = { [weak self] in self?.openSettings() }
        v.onDrag = { [weak self] started in
            guard let self else { return }
            self.dragging = started
            if started {
                self.stopGhost()
                self.log?(["art": "erlaubnis", "was": "ziehen", "schritt": self.step?.rawValue ?? ""])
            } else {
                self.nextLoop = Date().addingTimeInterval(1.5)
            }
        }
        p.contentView = v
        panel = p
        content = v
        return v
    }

    private func resizePanel() {
        guard let panel, let content else { return }
        let size = content.fittingSize
        var f = panel.frame
        f.origin.y += f.height - size.height
        f.size = NSSize(width: PermissionGuideView.width, height: size.height)
        panel.setFrame(f, display: true)
    }

    private func glide() {
        guard let panel, let content, let window = settingsWindow, let step else { return }
        let visible = PermissionGuideLayout.screen(for: window, screens: NSScreen.screens.map { (frame: $0.frame, visible: $0.visibleFrame) })
        if step == .screenRecording { refreshRealList(window: window) }
        let target = PermissionGuideLayout.target(window: window, visible: visible, list: realList)
        if !listLogged {
            listLogged = true
            log?(["art": "erlaubnis", "was": "ziel", "schritt": step.rawValue, "quelle": realList == nil ? "schaetzung" : "liste"])
        }
        let size = content.iconFrame.size
        let from = panel.convertToScreen(content.convert(content.iconFrame, to: nil))
        let to = NSRect(x: target.x - size.width / 2, y: target.y - size.height / 2, width: size.width, height: size.height)
        let g = ghost ?? makeGhost(size: size)
        animating = true
        if Aussehen.bewegungReduzieren {
            g.setFrame(to, display: true)
            g.alphaValue = 0
            g.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup({ c in c.duration = 0.3; g.animator().alphaValue = 0.75 },
                                                 completionHandler: { MainActor.assumeIsolated { self.fadeGhost(after: 0.9) } })
        } else {
            g.setFrame(from, display: true)
            g.alphaValue = 0.75
            g.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup({ c in
                c.duration = 0.9
                c.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                g.animator().setFrame(to, display: true)
            }, completionHandler: { MainActor.assumeIsolated { self.fadeGhost(after: 0.25) } })
        }
    }

    private func fadeGhost(after pause: Double) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(pause))
            guard let self, let g = self.ghost else { return }
            NSAnimationContext.runAnimationGroup({ c in c.duration = 0.4; g.animator().alphaValue = 0 },
                                                 completionHandler: { MainActor.assumeIsolated {
                                                     g.orderOut(nil)
                                                     self.animating = false
                                                     self.nextLoop = Date().addingTimeInterval(1.2)
                                                 } })
        }
    }

    private func stopGhost() {
        ghost?.orderOut(nil)
        animating = false
    }

    private func makeGhost(size: NSSize) -> Ebenenfenster {
        let g = Ebenenfenster(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        g.isOpaque = false
        g.backgroundColor = .clear
        g.hasShadow = false
        g.ignoresMouseEvents = true
        g.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        g.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let image = NSImageView(frame: NSRect(origin: .zero, size: size))
        image.image = PermissionGuideView.appIcon
        image.imageScaling = .scaleProportionallyUpOrDown
        image.autoresizingMask = [.width, .height]
        g.contentView = image
        ghost = g
        return g
    }

    private func refreshRealList(window: NSRect) {
        guard AXIsProcessTrusted(), let pid = NSRunningApplication.runningApplications(withBundleIdentifier: Self.settingsID).first?.processIdentifier,
              let primaryHeight = NSScreen.screens.first?.frame.height else { return }
        let sidebarEdge = window.minX + PermissionGuideLayout.sidebar(window)
        Task.detached(priority: .userInitiated) {
            let found = PermissionGuide.findList(pid: pid, primaryHeight: primaryHeight, rightOf: sidebarEdge)
            await MainActor.run { [weak self] in self?.realList = found }
        }
    }

    nonisolated private static func findList(pid: pid_t, primaryHeight: CGFloat, rightOf edge: CGFloat) -> NSRect? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        func value<T>(_ e: AXUIElement, _ name: String, _ type: T.Type) -> T? {
            var v: CFTypeRef?
            guard AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success else { return nil }
            return v as? T
        }
        func frame(_ e: AXUIElement) -> NSRect? {
            var p = CGPoint.zero, s = CGSize.zero
            guard let pv = value(e, kAXPositionAttribute, AXValue.self), let sv = value(e, kAXSizeAttribute, AXValue.self),
                  AXValueGetValue(pv, .cgPoint, &p), AXValueGetValue(sv, .cgSize, &s) else { return nil }
            return NSRect(x: p.x, y: primaryHeight - p.y - s.height, width: s.width, height: s.height)
        }
        guard let windows = value(app, kAXWindowsAttribute, [AXUIElement].self), let first = windows.first else { return nil }
        var queue: [(AXUIElement, Int)] = [(first, 0)], seen = 0, best: NSRect?
        while !queue.isEmpty, seen < 600 {
            let (e, depth) = queue.removeFirst()
            seen += 1
            let role = value(e, kAXRoleAttribute, String.self) ?? ""
            if ["AXTable", "AXOutline", "AXList"].contains(role), let f = frame(e), f.minX >= edge - 4, f.width >= 200, f.height >= 30,
               best == nil || f.width * f.height > best!.width * best!.height {
                best = f
            }
            if depth < 14, let children = value(e, kAXChildrenAttribute, [AXUIElement].self) { queue += children.map { ($0, depth + 1) } }
        }
        return best
    }

    static let settingsID = "com.apple.systempreferences"

    static func settingsWindowFrame() -> NSRect? {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: settingsID).first?.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let primaryHeight = NSScreen.screens.first?.frame.height else { return nil }
        var best: CGRect?
        for w in list where (w[kCGWindowOwnerPID as String] as? Int).map(pid_t.init) == pid && (w[kCGWindowLayer as String] as? Int) == 0 {
            guard let d = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: d),
                  r.width >= 300, r.height >= 200 else { continue }
            if best == nil || r.width * r.height > best!.width * best!.height { best = r }
        }
        return best.map { NSRect(x: $0.minX, y: primaryHeight - $0.maxY, width: $0.width, height: $0.height) }
    }
}

enum PermissionGuideLayout {
    static let gap: CGFloat = 12
    static let sidebarWidth: CGFloat = 230
    static let listTop: CGFloat = 150

    static func sidebar(_ window: NSRect) -> CGFloat { min(sidebarWidth, window.width * 0.4) }

    static func upperBand(_ window: NSRect) -> NSRect {
        NSRect(x: window.minX, y: window.minY + window.height * 0.3, width: window.width, height: window.height * 0.7)
    }

    static func screen(for window: NSRect, screens: [(frame: NSRect, visible: NSRect)]) -> NSRect {
        func area(_ r: NSRect) -> CGFloat { r.isNull ? 0 : r.width * r.height }
        return screens.max { area($0.frame.intersection(window)) < area($1.frame.intersection(window)) }?.visible ?? window
    }

    static func panelFrame(size: NSSize, window: NSRect, visible: NSRect) -> NSRect {
        let w = size.width, h = size.height
        func clampX(_ x: CGFloat) -> CGFloat { min(max(x, visible.minX + gap), visible.maxX - gap - w) }
        func clampY(_ y: CGFloat) -> CGFloat { min(max(y, visible.minY + gap), visible.maxY - gap - h) }
        let besideY = clampY(window.maxY - listTop - h / 2)
        let candidates = [
            NSRect(x: clampX(window.midX - w / 2), y: window.minY - gap - h, width: w, height: h),
            NSRect(x: window.maxX + gap, y: besideY, width: w, height: h),
            NSRect(x: window.minX - gap - w, y: besideY, width: w, height: h),
            NSRect(x: clampX(window.midX - w / 2), y: max(window.minY, visible.minY) + gap, width: w, height: h),
            NSRect(x: clampX(window.midX - w / 2), y: window.maxY + gap, width: w, height: h),
        ]
        let band = upperBand(window)
        if let good = candidates.first(where: { visible.contains($0) && !$0.intersects(band) }) { return good }
        return NSRect(x: clampX(window.midX - w / 2), y: clampY(max(window.minY, visible.minY) + gap), width: w, height: h)
    }

    static func target(window: NSRect, visible: NSRect, list: NSRect?) -> NSPoint {
        var p: NSPoint
        if let l = list, l.width > 40, l.height > 20 {
            p = NSPoint(x: l.midX, y: l.maxY - min(28, l.height / 2))
        } else {
            let left = window.minX + sidebar(window)
            p = NSPoint(x: left + (window.maxX - left) / 2, y: window.maxY - min(listTop, window.height * 0.45))
        }
        let area = window.intersection(visible)
        guard !area.isNull, area.width > 0, area.height > 0 else { return p }
        let minX = min(max(window.minX + sidebar(window) + 24, area.minX + 24), area.maxX - 1)
        let maxX = max(area.maxX - 24, minX)
        p.x = min(max(p.x, minX), maxX)
        p.y = min(max(p.y, area.minY + 24), area.maxY - 24)
        return p
    }
}

@MainActor
final class PermissionGuideView: NSView, NSDraggingSource {
    static let width: CGFloat = 340
    static let appIcon: NSImage = Bundle.main.bundlePath.hasSuffix(".app") ? NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        : NSImage(contentsOfFile: "Resources/AppIcon.icns") ?? NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)

    var onClose: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onDrag: ((Bool) -> Void)?

    private let stepLabel = NSTextField(labelWithString: "")
    private let message = NSTextField(wrappingLabelWithString: "")
    private let hint = NSTextField(wrappingLabelWithString: "")
    private let icon = DragIcon()
    private let close = NSButton()
    private let openButton = NSButton(title: L("Open System Settings"), target: nil, action: nil)
    private let column = NSStackView()

    var iconFrame: NSRect { icon.convert(icon.bounds, to: self) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.masksToBounds = true

        stepLabel.font = Aussehen.schrift(.klein)
        message.font = Aussehen.schrift(.text, .semibold)
        hint.font = Aussehen.schrift(.hinweis)
        for t in [message, hint] { t.preferredMaxLayoutWidth = Self.width - 32 - 56 - 12 }

        icon.image = Self.appIcon
        icon.source = self
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant: 56), icon.heightAnchor.constraint(equalToConstant: 56)])
        icon.setAccessibilityLabel(L("Drag Honeyguide into the list."))

        close.bezelStyle = .inline
        close.isBordered = false
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: L("Close"))
        close.target = self
        close.action = #selector(closeClicked)
        openButton.target = self
        openButton.action = #selector(openClicked)
        openButton.bezelStyle = .rounded

        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 4
        column.addArrangedSubview(message)
        column.addArrangedSubview(hint)
        column.addArrangedSubview(openButton)
        column.setCustomSpacing(10, after: hint)

        let row = NSStackView(views: [icon, column])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        let top = NSStackView(views: [stepLabel, NSView(), close])
        top.orientation = .horizontal
        let all = NSStackView(views: [top, row])
        all.orientation = .vertical
        all.alignment = .leading
        all.spacing = 8
        all.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 14, right: 12)
        all.translatesAutoresizingMaskIntoConstraints = false
        addSubview(all)
        NSLayoutConstraint.activate([
            all.leadingAnchor.constraint(equalTo: leadingAnchor), all.trailingAnchor.constraint(equalTo: trailingAnchor),
            all.topAnchor.constraint(equalTo: topAnchor), all.bottomAnchor.constraint(equalTo: bottomAnchor),
            top.widthAnchor.constraint(equalTo: all.widthAnchor, constant: -28),
            widthAnchor.constraint(equalToConstant: Self.width),
        ])
        paint()
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(step: PermissionGuide.Step, number: Int, fallback: Bool) {
        stepLabel.stringValue = L("Step %ld of %ld", number, 2)
        message.stringValue = step == .accessibility ? L("Drag Honeyguide into the list.")
                                                     : L("Drag Honeyguide into the list, then click “Quit & Reopen”.")
        hint.stringValue = L("Already in the list? Turn on its switch.")
        hint.isHidden = false
        icon.isHidden = false
        openButton.isHidden = !fallback
        paint()
    }

    func showDone() {
        message.stringValue = "✓ " + L("Allowed")
        hint.isHidden = true
        openButton.isHidden = true
    }

    func paint() {
        let p = Aussehen.palette
        appearance = Aussehen.appearance
        window?.appearance = Aussehen.appearance
        layer?.backgroundColor = p.grund.cgColor
        layer?.borderColor = p.rand.cgColor
        layer?.borderWidth = p.randBreite
        message.textColor = p.text
        stepLabel.textColor = p.text2
        hint.textColor = p.text2
        close.contentTintColor = p.text2
    }

    @objc private func closeClicked() { onClose?() }
    @objc private func openClicked() { onOpenSettings?() }

    func startDrag(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
        item.setDraggingFrame(icon.bounds, contents: icon.image)
        icon.beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .generic, .link] : []
    }
    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) { onDrag?(true) }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) { onDrag?(false) }
}

final class DragIcon: NSImageView {
    weak var source: PermissionGuideView?
    override func mouseDown(with event: NSEvent) { source?.startDrag(with: event) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override var mouseDownCanMoveWindow: Bool { false }
}
