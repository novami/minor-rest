import AppKit
import SwiftUI

/// Hlavní menu a zkratky (PLAN 8.7) – jediný zdroj zkratek.
struct AppCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button(t("menu.about")) { AboutPanel.show() }
        }
        CommandGroup(replacing: .appSettings) {
            Button(t("settings.title") + "…") { SettingsWindow.shared.show(model: model) }
                .keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button(t("menu.newRequest")) { Task { await model.tree.createRequest(near: nil) } }
                .keyboardShortcut("n")
            Button(t("menu.newFolder")) { Task { await model.tree.createFolder(near: nil) } }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Divider()
            Button(t("menu.importOpenAPI")) { model.startImport() }
        }
        CommandGroup(replacing: .saveItem) {
            Button(t("menu.save")) { Task { await model.tabs.save() } }
                .keyboardShortcut("s")
            Button(t("menu.saveResponse")) { model.saveResponse() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
            Divider()
            Button(t("menu.closeTab")) { Task { await model.tabs.close() } }
                .keyboardShortcut("w")
        }
        CommandMenu(t("menu.request")) {
            Button(t("menu.send")) { model.send() }
                .keyboardShortcut(.return)
            Button(t("menu.cancel")) { model.cancelRun() }
                .keyboardShortcut(".")
            Divider()
            Button(t("menu.copyCurl")) { model.copyCurl() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
            Button(t("menu.duplicate")) { Task { await model.tree.duplicate(model.tree.selection) } }
                .keyboardShortcut("d")
            Button(t("menu.focusUrl")) { model.tabs.focusURL() }
                .keyboardShortcut("l")
            Divider()
            Button(t("menu.environment")) { model.openEnvironments() }
                .keyboardShortcut("e")
        }
        CommandGroup(after: .textEditing) {
            Divider()
            find("menu.find", .showFindInterface, "f")
            find("menu.findNext", .nextMatch, "g")
            find("menu.findPrevious", .previousMatch, "g", [.command, .shift])
        }
        CommandGroup(replacing: .sidebar) {
            Button(t("menu.toggleSidebar")) { model.toggleSidebar() }
                .keyboardShortcut("b")
        }
    }

    /// Hledání v textovém poli s fokusem (`NSTextFinder` v `CodeTextView`); akce čte `tag` odesílatele.
    private func find(
        _ key: String, _ action: NSTextFinder.Action, _ shortcut: KeyEquivalent,
        _ modifiers: EventModifiers = .command
    ) -> some View {
        Button(t(key)) {
            let sender = NSMenuItem()
            sender.tag = action.rawValue
            NSApp.sendAction(#selector(NSTextView.performTextFinderAction(_:)), to: nil, from: sender)
        }
        .keyboardShortcut(shortcut, modifiers: modifiers)
    }
}

/// Standardní okno O aplikaci, doplněné o popis, odkaz na repozitář a licence.
@MainActor
enum AboutPanel {
    static func show() {
        // prázdná `.version` skryje závorku s číslem buildu, které je shodné s verzí
        NSApp.orderFrontStandardAboutPanel(options: [.version: "", .credits: credits()])
        NSApp.activate()
    }

    private static func credits() -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.paragraphSpacing = 6
        let base: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style,
        ]
        let text = NSMutableAttributedString(string: t("app.about") + "\n", attributes: base)
        let repo = Bundle.main.object(forInfoDictionaryKey: "MinorUpdateRepository") as? String
        if let repo, let url = URL(string: "https://github.com/\(repo)") {
            let link = base.merging([.link: url]) { $1 }
            text.append(NSAttributedString(string: "github.com/\(repo)\n", attributes: link))
        }
        text.append(NSAttributedString(string: t("about.license") + "\n", attributes: base))
        if let url = Bundle.main.url(forResource: "THIRD-PARTY-LICENSES", withExtension: "txt") {
            let link = base.merging([.link: url]) { $1 }
            text.append(NSAttributedString(string: t("about.thirdParty"), attributes: link))
        }
        return text
    }
}
