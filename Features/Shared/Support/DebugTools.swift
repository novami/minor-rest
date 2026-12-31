import AppKit
import MinorUpdater

/// Ladicí přepínače pro ověřování UI z příkazové řádky (jen Debug build, bez oprávnění k nahrávání obrazovky):
/// `--snapshot <soubor.png>` vykreslí hlavní okno do PNG, `--dump-menu <soubor.txt>` vypíše menu,
/// `--snapshot-delay <s>` odloží snímek (výchozí 1,5 s),
/// `--quit-after-debug` pak aplikaci ukončí, `--workspace-dir <adresář>` použije jiný adresář pro
/// `workspace.yaml` (testy nesahají na skutečný), `--section <params|body|headers|settings|docs>` výchozí záložka
/// otevřených tabů, `--debug-edit-docs <text>` po startu přepíše dokumentaci aktivního tabu (neuložený stav),
/// `--scope-tab <vars|headers|auth|http>` výchozí záložka nastavení projektu,
/// `--debug-open <import|settings|environments|project-settings|new-project|about>`
/// otevře průvodce importem (`--debug-import <soubor>` načte specifikaci), okno Nastavení nebo sheet,
/// `--snapshot` pak uloží i ostatní okna a sheety jako `<soubor>-2.png` …,
/// `--debug-send` po startu odešle aktivní tab, `--response-mode <pretty|raw|preview>` pak přepne pohled těla,
/// `--response-section <body|headers|cookies|timing|sent|redirects>` záložku odpovědi, `--response-filter <jsonpath>`
/// filtr těla,
/// `--debug-env <název>` vybere prostředí aktivního projektu, `--debug-secret <název>=<hodnota>` do něj uloží tajnou
/// proměnnou, `--debug-no-keychain` drží tajemství jen v paměti (Keychain se nečte, v Release bez účinku).
/// `--clicks <scéna>` ovládá aplikaci myší a klávesami, spouští ho `Scripts/clicks.sh`.
/// `--debug-update <dny>` nabídne novější verzi, která už tolik dní čeká.
/// Jazyk lze vynutit standardním `-AppleLanguages '(en)'`.
enum DebugTools {
    /// Náhradní adresář workspace (`--workspace-dir`), v Release vždy `nil`.
    static var workspaceDirectory: URL? {
        #if DEBUG
            value("--workspace-dir").map { URL(fileURLWithPath: $0) }
        #else
            nil
        #endif
    }

    /// Výchozí záložka editoru (`--section`), v Release vždy `nil`.
    static var initialSection: String? {
        #if DEBUG
            value("--section")
        #else
            nil
        #endif
    }

    /// Výchozí záložka nastavení projektu/složky (`--scope-tab <vars|headers|auth|http>`), v Release vždy `nil`.
    static var scopeTab: String? {
        #if DEBUG
            value("--scope-tab")
        #else
            nil
        #endif
    }

    /// Výchozí záložka sidebaru (`--sidebar-tab history`), v Release vždy 0.
    static var initialSidebarTab: Int {
        #if DEBUG
            value("--sidebar-tab") == "history" ? 1 : 0
        #else
            0
        #endif
    }

    private static func value(_ flag: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        return args.firstIndex(of: flag).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
    }
}

#if DEBUG
    @MainActor
    extension DebugTools {
        static func runIfRequested(_ model: AppModel) {
            let args = ProcessInfo.processInfo.arguments
            if let docs = value("--debug-edit-docs") {
                Task {
                    try? await Task.sleep(for: .seconds(1))
                    model.tabs.edit { $0.draft.docs = docs }
                }
            }
            if let env = value("--debug-env") {
                Task {
                    try? await Task.sleep(for: .seconds(0.5))
                    await selectEnvironment(model, env, secret: value("--debug-secret"))
                }
            }
            if let days = value("--debug-update").flatMap(Int.init) {
                model.updater.simulateWaiting(SemanticVersion(major: 1, minor: 2, patch: 3), days: days)
            }
            if args.contains("--debug-send") { scheduleSend(model) }
            if args.contains("--debug-sequence") { scheduleSequence(model) }
            if let what = value("--debug-open") { scheduleOpen(model, what) }
            scheduleSnapshot(quit: args.contains("--quit-after-debug"))
            if let scene = value("--clicks"), let folder = value("--clicks-dir") {
                let ports = (value("--clicks-ports") ?? "").split(separator: " ").compactMap { Int($0) }
                ClickCheck(model, folder: URL(fileURLWithPath: folder), ports: ports).start(scene)
            }
        }

        /// `--debug-open import` (s `--debug-import <soubor>` rovnou načte specifikaci), okno nebo sheet.
        private static func scheduleOpen(_ model: AppModel, _ what: String) {
            Task {
                try? await Task.sleep(for: .seconds(0.8))
                switch what {
                case "about": AboutPanel.show()
                case "import": model.startImport(file: value("--debug-import").map { URL(fileURLWithPath: $0) })
                case "settings": SettingsWindow.shared.show(model: model)
                case "environments": model.openEnvironments()
                case "project-settings": model.openScopeSettings(.project)
                case "new-project": model.showNewProject = true
                default: break
                }
            }
        }

        private static func scheduleSend(_ model: AppModel) {
            Task {
                try? await Task.sleep(for: .seconds(1))
                model.send()
                if let mode = value("--response-mode").flatMap(BodyMode.init), let tab = model.tabs.active {
                    try? await Task.sleep(for: .seconds(1))
                    model.runs.setMode(tab.id, mode)
                }
                if let expr = value("--response-filter"), let tab = model.tabs.active {
                    model.runs.filters[tab.id] = expr
                }
                applyResponseSection(model)
            }
        }

        /// Odešle všechny otevřené taby popořadě; `--debug-save N` pak uloží N verzí odpovědi posledního tabu.
        private static func scheduleSequence(_ model: AppModel) {
            Task {
                try? await Task.sleep(for: .seconds(1))
                for tab in model.tabs.list {
                    model.tabs.activate(tab.id)
                    model.send()
                    try? await Task.sleep(for: .seconds(1.5))
                }
                if let num = value("--debug-save").flatMap(Int.init), let tab = model.tabs.active {
                    for _ in 0..<num {
                        await model.runs.saveResponse(tab.id, projectID: tab.projectID, requestID: tab.draft.id)
                    }
                }
                applyResponseSection(model)
            }
        }

        private static func applyResponseSection(_ model: AppModel) {
            if let section = value("--response-section").flatMap(ResponseSection.init) {
                model.tabs.edit { $0.responseSection = section }
            }
        }

        private static func scheduleSnapshot(quit: Bool) {
            let snapshot = value("--snapshot")
            let menu = value("--dump-menu")
            guard snapshot != nil || menu != nil else { return }
            Task {
                try? await Task.sleep(for: .seconds(value("--snapshot-delay").flatMap(Double.init) ?? 1.5))
                if let snapshot { writeSnapshot(to: snapshot) }
                if let menu { try? dumpMenu().write(toFile: menu, atomically: true, encoding: .utf8) }
                if quit { NSApp.terminate(nil) }
            }
        }

        private static func selectEnvironment(_ model: AppModel, _ name: String, secret: String?) async {
            let pid = model.projects.activeID
            await model.environments.load(pid)
            guard var env = model.environments.environments(pid).first(where: { $0.name == name }) else { return }
            model.environments.select(pid, env.id)
            guard let secret, let eq = secret.firstIndex(of: "="),
                let project = try? await model.projects.project(pid)
            else { return }
            let val = Var(name: String(secret[..<eq]), value: String(secret[secret.index(after: eq)...]), secret: true)
            env.vars.removeAll { $0.name == val.name }
            env.vars.append(val)
            do {
                try project.saveEnvironment(env, secrets: model.environments.secrets)
            } catch {
                AppLog.app.error("debug-secret: \(error.localizedDescription, privacy: .public)")
            }
            await model.environments.load(pid)
        }

        /// Hlavní okno do `path`, další viditelná okna a sheety do `<path bez .png>-2.png` …
        private static func writeSnapshot(to path: String) {
            let windows = NSApp.windows.filter { $0.isVisible && $0.contentView != nil }
                .sorted { $0.isMainWindow && !$1.isMainWindow }
            for (i, window) in windows.enumerated() {
                let target = i == 0 ? path : path.replacingOccurrences(of: ".png", with: "-\(i + 1).png")
                if savePicture(of: window, to: target) { continue }
                guard let view = window.contentView?.superview ?? window.contentView,
                    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
                else { continue }
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: target))
            }
        }

        /// Skutečný obraz okna i s horní lištou, kterou kreslí systém. Vlastní okna smí aplikace číst bez oprávnění.
        private static func savePicture(of window: NSWindow, to path: String) -> Bool {
            typealias Create = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
            guard window.occlusionState.contains(.visible),
                let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
                let image = unsafeBitCast(symbol, to: Create.self)(.null, 8, UInt32(window.windowNumber), 1)?
                    .takeRetainedValue()
            else { return false }
            let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            return (try? data?.write(to: URL(fileURLWithPath: path))) != nil
        }

        private static func dumpMenu() -> String {
            var out = ""
            func walk(_ menu: NSMenu, _ depth: Int) {
                for item in menu.items where !item.isSeparatorItem && !item.isHidden && !item.isAlternate {
                    var key = ""
                    if !item.keyEquivalent.isEmpty {
                        let map = item.keyEquivalentModifierMask
                        key =
                            (map.contains(.control) ? "⌃" : "") + (map.contains(.option) ? "⌥" : "")
                            + (map.contains(.shift) ? "⇧" : "") + (map.contains(.command) ? "⌘" : "")
                            + (item.keyEquivalent == "\r" ? "↩" : item.keyEquivalent.uppercased())
                    }
                    out += String(repeating: "  ", count: depth) + item.title + (key.isEmpty ? "" : "  [\(key)]") + "\n"
                    if let sub = item.submenu { walk(sub, depth + 1) }
                }
            }
            if let main = NSApp.mainMenu { walk(main, 0) }
            return out
        }
    }
#endif
