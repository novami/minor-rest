import AppKit
import MinorUpdater
import SwiftUI

@main
struct MinorRESTApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    private var model: AppModel { delegate.model }

    init() {
        // AppKit would otherwise open launch arguments as files and alert that they cannot be opened.
        UserDefaults.standard.register(defaults: ["NSTreatUnknownArgumentsAsOpen": "NO"])
    }

    var body: some Scene {
        Window("MinorREST", id: "main") {
            MainView()
                .environment(model)
        }
        .defaultSize(width: 1280, height: 800)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified)
        .commands { AppCommands(model: model) }
    }
}

/// Ukončení (Cmd+Q, zavření hlavního okna) s neuloženými taby: Uložit / Neukládat / Zrušit.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.updater.presentNotices(labels: UpdateNoticeLabels(
            installedTitle: t("updates.installedTitle"),
            installedText: { old, new in
                MainActor.assumeIsolated { t("updates.installedText", ["old": old, "new": new]) }
            },
            failedTitle: t("updates.failedTitle"),
            failedText: { version, reason in
                MainActor.assumeIsolated {
                    reason.map { t("updates.failedText", ["version": version, "reason": updateErrorText($0)]) }
                        ?? t("updates.notStarted", ["version": version])
                }
            },
            ok: t("common.ok"),
            whatsNew: t("updates.whatsNew"),
            releasePage: t("updates.releasePage"),
            installedNotes: t("updates.notes")))
        model.updater.startAutomaticChecks()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Smaže temp soubory těl odpovědí; engine běží mimo hlavní vlákno, čekání je omezené.
    func applicationWillTerminate(_ notification: Notification) {
        let done = DispatchSemaphore(value: 0)
        let engine = model.runs.engine
        Task.detached {
            await engine.close()
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        switch model.tabs.askBeforeQuit() {
        case nil: return .terminateCancel
        case false?: return .terminateNow
        case true?:
            Task { NSApp.reply(toApplicationShouldTerminate: await model.tabs.saveAll()) }
            return .terminateLater
        }
    }
}
