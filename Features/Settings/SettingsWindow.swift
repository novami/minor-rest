import AppKit
import SwiftUI

/// Okno Nastavení se záložkami v toolbaru z AppKitu. (Scéna Settings ze SwiftUI zvýrazňuje tlačítka záložek
/// při najetí myší.) Popisky záložek kreslí AppKit, po změně jazyka se proto přepíšou zvlášť.
@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shared = SettingsWindow()
    private var window: NSWindow?

    func show(model: AppModel) {
        if window == nil { window = makeWindow(model) }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    private func makeWindow(_ model: AppModel) -> NSWindow {
        let tabs = TitledTabs()
        tabs.tabStyle = .toolbar
        func add(_ key: String, _ symbol: String, _ content: some View) {
            let host = NSHostingController(rootView: content.environment(model).frame(width: 560, height: 480))
            host.sizingOptions = .preferredContentSize
            let item = NSTabViewItem(viewController: host)
            item.identifier = key
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            tabs.addTabViewItem(item)
        }
        add("settings.tab.general", "gearshape", GeneralSettingsTab())
        add("settings.tab.requests", "arrow.up.arrow.down", RequestsSettingsTab())
        add("settings.tab.responses", "doc.text", ResponsesSettingsTab())
        add("updates.section", "arrow.triangle.2.circlepath", UpdatesSettingsTab())
        tabs.translate()
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }

    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async { self.window = nil }
    }
}

/// Titulek okna sleduje vybranou záložku, popisky jazyk aplikace.
private final class TitledTabs: NSTabViewController {
    func translate() {
        withObservationTracking {
            for item in tabViewItems { if let key = item.identifier as? String { item.label = t(key) } }
        } onChange: { [weak self] in
            Task { @MainActor in self?.translate() }  // hlásí se ještě před změnou
        }
        if tabViewItems.indices.contains(selectedTabViewItemIndex) {
            title = tabViewItems[selectedTabViewItemIndex].label
        }
    }

    override func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?) {
        super.tabView(tabView, didSelect: item)
        if let item { title = item.label }
    }
}
