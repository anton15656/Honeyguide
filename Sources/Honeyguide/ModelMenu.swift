import AppKit
import SwiftUI

enum ModelMenu {
    enum Kind { case choose, refused, address }

    final class Item: NSObject {
        let kind: Kind
        let choice: ModelChoice?
        let entry: ModelEntry?
        init(_ kind: Kind, choice: ModelChoice? = nil, entry: ModelEntry? = nil) {
            self.kind = kind
            self.choice = choice
            self.entry = entry
        }
    }

    static func refusal(_ e: ModelEntry) -> String {
        L("“%@” can't see pictures. Honeyguide shows the model your screen as a picture, so it needs one that does.", e.choice.name)
    }

    @MainActor
    static func build(claude: [ModelEntry], chatgpt: [ModelEntry], local: [LocalServer], claudeProblem: String?, chatgptProblem: String?,
                      current: ModelChoice, recent: [ModelChoice], target: AnyObject?, action: Selector) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ item: Item?, to m: NSMenu = menu, tip: String? = nil) {
            let i = NSMenuItem(title: title, action: item == nil ? nil : action, keyEquivalent: "")
            i.target = item == nil ? nil : target
            i.representedObject = item
            i.isEnabled = item != nil
            i.toolTip = tip
            if item?.kind == .refused {
                i.attributedTitle = NSAttributedString(string: title, attributes: [.foregroundColor: NSColor.disabledControlTextColor])
            }
            m.addItem(i)
        }
        func entries(_ list: [ModelEntry], to m: NSMenu) {
            for e in list {
                if e.selectable {
                    let tip = e.vision == nil ? L("%@ doesn't say whether this model sees pictures. If it doesn't, the answer will say so.", e.choice.program ?? "")
                                              : e.detail
                    add(title(e), Item(.choose, choice: e.choice, entry: e), to: m, tip: tip)
                } else {
                    add(title(e), Item(.refused, choice: e.choice, entry: e), to: m, tip: refusal(e))
                }
            }
        }
        func provider(_ heading: String, _ list: [ModelEntry], problem: String?, moreTitle: String) {
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title: heading))
            if list.isEmpty { add(problem ?? L("Loading the list …"), nil); return }
            entries(list.filter { !$0.more }, to: menu)
            let older = list.filter(\.more)
            guard !older.isEmpty else { return }
            let sub = NSMenu()
            sub.autoenablesItems = false
            entries(older, to: sub)
            let i = NSMenuItem(title: moreTitle, action: nil, keyEquivalent: "")
            i.submenu = sub
            menu.addItem(i)
        }

        menu.addItem(.sectionHeader(title: L("Recently used")))
        for c in ModelChoice.addingRecent(current, to: recent) {
            add(c.fullName, Item(.choose, choice: c))
        }
        provider("Claude", claude, problem: claudeProblem, moreTitle: L("More Claude models"))
        provider("ChatGPT", chatgpt, problem: chatgptProblem, moreTitle: L("More ChatGPT models"))
        if local.isEmpty {
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title: L("On this Mac")))
            add(L("No program for local models is running (Ollama, LM Studio, llama.cpp, Jan, …)"), nil)
        }
        for s in local {
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title: s.program))
            if s.models.isEmpty { add(L("No models in %@ yet", s.program), nil) }
            entries(s.models, to: menu)
        }
        menu.addItem(.separator())
        add(L("Custom address …"), Item(.address))
        return menu
    }

    static func title(_ e: ModelEntry) -> String {
        if e.choice.provider == .chatgpt, e.choice.model.isEmpty { return L("Codex standard (%@)", e.detail ?? "ChatGPT") }
        return e.choice.name
    }

    static func selectedIndex(in menu: NSMenu, current: ModelChoice) -> Int? {
        menu.items.firstIndex { ($0.representedObject as? Item)?.choice?.sameModel(as: current) == true }
    }
}

struct ModelPopup: NSViewRepresentable {
    @ObservedObject var catalog: ModelCatalog
    let current: ModelChoice
    let choose: (ModelChoice) -> Void
    let refused: (ModelEntry) -> Void
    let address: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSPopUpButton {
        let b = NSPopUpButton(frame: .zero, pullsDown: false)
        b.cell?.lineBreakMode = .byTruncatingTail
        b.setContentHuggingPriority(.defaultLow, for: .horizontal)
        context.coordinator.button = b
        return b
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView b: NSPopUpButton, context: Context) -> CGSize? {
        CGSize(width: Self.breite(b, angeboten: proposal.width), height: b.intrinsicContentSize.height)
    }

    static func breite(_ b: NSPopUpButton, angeboten: CGFloat?) -> CGFloat {
        let mass = NSPopUpButton(frame: .zero, pullsDown: false)
        mass.font = b.font
        mass.controlSize = b.controlSize
        mass.addItem(withTitle: b.titleOfSelectedItem ?? "")
        let natuerlich = mass.intrinsicContentSize.width
        return max(80, min(natuerlich, angeboten.flatMap { $0.isFinite ? $0 : nil } ?? natuerlich))
    }

    func updateNSView(_ b: NSPopUpButton, context: Context) {
        context.coordinator.popup = self
        let menu = ModelMenu.build(claude: catalog.claude, chatgpt: catalog.chatgpt, local: catalog.local,
                                   claudeProblem: catalog.claudeProblem, chatgptProblem: catalog.chatgptProblem,
                                   current: current, recent: ModelChoice.recent, target: context.coordinator, action: #selector(Coordinator.chosen(_:)))
        b.menu = menu
        context.coordinator.reselect()
    }

    @MainActor
    final class Coordinator: NSObject {
        weak var button: NSPopUpButton?
        var popup: ModelPopup?

        func reselect() {
            guard let b = button, let menu = b.menu, let p = popup else { return }
            if let i = ModelMenu.selectedIndex(in: menu, current: p.current) { b.selectItem(at: i) }
        }

        @objc func chosen(_ sender: NSMenuItem) {
            guard let item = sender.representedObject as? ModelMenu.Item, let p = popup else { return }
            switch item.kind {
            case .choose: if let c = item.choice { p.choose(c) }
            case .refused: if let e = item.entry { p.refused(e) }
            case .address: p.address()
            }
            DispatchQueue.main.async { self.reselect() }
        }
    }
}
