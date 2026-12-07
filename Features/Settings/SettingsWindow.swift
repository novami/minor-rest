import AppKit
import SwiftUI

/// Okno Nastavení se záložkami v toolbaru z AppKitu. (Scéna Settings ze SwiftUI zvýrazňuje tlačítka záložek
/// při najetí myší.) Po zavření se okno zahodí, aby se po změně jazyka znovu sestavilo s novými popisky.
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
        func add(_ title: String, _ symbol: String, _ content: some View) {
            let host = NSHostingController(rootView: content.environment(model).frame(width: 560, height: 480))
            host.sizingOptions = .preferredContentSize
            let item = NSTabViewItem(viewController: host)
            item.label = title
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            tabs.addTabViewItem(item)
        }
        add(t("settings.tab.general"), "gearshape", GeneralSettingsTab())
        add(t("settings.tab.requests"), "arrow.up.arrow.down", RequestsSettingsTab())
        add(t("settings.tab.responses"), "doc.text", ResponsesSettingsTab())
        add(t("updates.section"), "arrow.triangle.2.circlepath", UpdatesSettingsTab())
        tabs.title = tabs.tabViewItems.first?.label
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

/// Titulek okna sleduje vybranou záložku.
private final class TitledTabs: NSTabViewController {
    override func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?) {
        super.tabView(tabView, didSelect: item)
        if let item { title = item.label }
    }
}
