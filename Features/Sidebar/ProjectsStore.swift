import AppKit
import Observation

/// Otevřené projekty a aktivní projekt; seznam cest a aktivní projekt se zrcadlí do workspace.
@MainActor @Observable
final class ProjectsStore {
    private(set) var list: [ProjectInfo] = []
    private(set) var restored = false

    private static let bindingsKey = "projects.paths"
    /// ID a cesty projektů známých před navázáním účtů Keychainu na ID projektu; jen ty smí převzít staré.
    private static let legacyKey = "secrets.legacyProjects"

    @ObservationIgnored let registry = ProjectRegistry()
    @ObservationIgnored private let workspace: WorkspaceStore
    @ObservationIgnored private let toasts: ToastCenter
    @ObservationIgnored private var watcher: ProjectWatcher?
    @ObservationIgnored private var watched: Set<String> = []
    /// Cesty, které při startu nešly otevřít (smazané, přesunuté, nečitelné). Ve workspace zůstávají,
    /// uživatel je může najít na novém místě nebo odebrat.
    private(set) var unavailable: [String] = []
    /// Změna souborů projektu na disku (volá se na hlavním vlákně).
    @ObservationIgnored var onDiskChange: ((String, [String]?) -> Void)?

    init(workspace: WorkspaceStore, toasts: ToastCenter) {
        self.workspace = workspace
        self.toasts = toasts
        watcher = ProjectWatcher { [weak self] id, rels in
            Task { @MainActor in await self?.diskChanged(id, rels) }
        }
        if UserDefaults.standard.stringArray(forKey: Self.legacyKey) == nil {
            let bound = UserDefaults.standard.dictionary(forKey: Self.bindingsKey)?.keys.map { $0 } ?? []
            UserDefaults.standard.set(bound + workspace.ws.projects, forKey: Self.legacyKey)
        }
    }

    /// Otevře projekt v registru; známý projekt převezme staré účty Keychainu jen jednou.
    private func register(_ dir: URL) async throws -> Project {
        var known = UserDefaults.standard.stringArray(forKey: Self.legacyKey) ?? []
        let keys = [dir.path, Project.id(at: dir)].compactMap(\.self)
        let claim = keys.contains(where: known.contains)
        let project = try await registry.open(dir, claimLegacy: claim)
        if claim {
            known.removeAll(where: keys.contains)
            UserDefaults.standard.set(known, forKey: Self.legacyKey)
        }
        return project
    }

    var activeID: String { workspace.ws.activeProject }
    var active: ProjectInfo? { list.first { $0.id == activeID } }

    /// Znovu otevře projekty z workspace; nečitelné vynechá (zapíše do logu).
    func restore(openProjects: Bool = true) async {
        guard openProjects else {
            workspace.update {
                ($0.projects, $0.activeProject, $0.tabs, $0.activeTab) = ([], "", [:], [:])
            }
            restored = true
            return
        }
        unavailable = []
        for path in workspace.ws.projects {
            do {
                let dir = URL(fileURLWithPath: path)
                guard allow(dir) else {
                    unavailable.append(path)
                    continue
                }
                _ = try await register(dir)
            } catch {
                AppLog.app.error(
                    "projekt \(path, privacy: .public) nelze otevřít: \(error.localizedDescription, privacy: .public)")
                unavailable.append(path)
                if FileManager.default.fileExists(atPath: path) {
                    toasts.show(t("project.restoreFailed", ["path": path]), isError: true, seconds: 8)
                }
            }
        }
        await sync(activate: nil)
        restored = true
    }

    func activate(_ id: String) {
        workspace.update { $0.activeProject = id }
    }

    /// Založí projekt v podadresáři `parentDir` a aktivuje ho.
    func create(name: String, in parentDir: URL) async -> Bool {
        do {
            let project = try Project.create(name: name, in: parentDir)
            _ = allow(project.root)
            await registry.add(project)
            await sync(activate: project.info.id)
            return true
        } catch {
            toasts.show(errorText(error), isError: true, seconds: 5)
            return false
        }
    }

    /// Přidá existující adresář projektu (např. právě naimportovaný) a aktivuje ho.
    func adopt(_ dir: URL) async -> Bool {
        do {
            guard allow(dir) else { return false }
            let project = try await open(dir)
            await sync(activate: project.info.id)
            return true
        } catch {
            toasts.show(errorText(error), isError: true, seconds: 5)
            return false
        }
    }

    private func chooseDirectory(prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = prompt.replacingOccurrences(of: "…", with: "")
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Najde nenalezený projekt na novém místě (adresář s `minorrest.yaml`); zůstanou mu taby i prostředí.
    func relocate(_ oldPath: String) async {
        guard let dir = chooseDirectory(prompt: t("project.locate")) else { return }
        await relocate(oldPath, to: dir)
    }

    func relocate(_ oldPath: String, to dir: URL) async {
        guard Project.isProjectDir(dir) else {
            toasts.show(t("project.notProjectDir", ["path": dir.path]), isError: true, seconds: 6)
            return
        }
        let bindings = UserDefaults.standard.dictionary(forKey: Self.bindingsKey) as? [String: String] ?? [:]
        let expected = bindings.filter { $0.value == oldPath }.keys
        if let id = Project.id(at: dir), !expected.isEmpty, !expected.contains(id) {
            toasts.show(t("project.differentProject", ["path": dir.path]), isError: true, seconds: 6)
            return
        }
        do {
            guard allow(dir) else { return }
            let project = try await open(dir)
            unavailable.removeAll { $0 == oldPath }
            await sync(activate: project.info.id)
        } catch {
            toasts.show(errorText(error), isError: true, seconds: 5)
        }
    }

    /// Odebere nenalezený projekt ze seznamu (soubory na disku se nemění).
    func forget(_ path: String) async {
        unavailable.removeAll { $0 == path }
        await sync(activate: nil)
    }

    /// Přesune adresář projektu do `parent` a znovu ho otevře; při chybě zůstane na původním místě.
    func move(_ id: String, toParent parent: URL) async -> Bool {
        guard let info = list.first(where: { $0.id == id }) else { return false }
        let src = URL(fileURLWithPath: info.path)
        let dest = parent.appending(path: src.lastPathComponent, directoryHint: .isDirectory).standardizedFileURL
        guard dest.path != src.path else { return true }
        guard !dest.path.hasPrefix(src.path + "/"), !FileManager.default.fileExists(atPath: dest.path) else {
            toasts.show(t("project.moveExists", ["path": dest.path]), isError: true, seconds: 6)
            return false
        }
        watcher?.remove(id: id)
        watched.remove(id)
        try? await registry.close(id)
        do {
            try FileManager.default.moveItem(at: src, to: dest)
            _ = allow(dest)
            _ = try await open(dest)
            await sync(activate: id)
            return true
        } catch {
            toasts.show(errorText(error), isError: true, seconds: 6)
            let files = FileManager.default
            if !files.fileExists(atPath: src.path) { try? files.moveItem(at: dest, to: src) }
            let current = files.fileExists(atPath: src.path) ? src : dest
            _ = allow(current)
            if (try? await register(current)) == nil { unavailable.append(current.path) }
            await sync(activate: id)
            return false
        }
    }

    /// Výběr adresáře; adresář bez projektu nabídne založit (název = název adresáře).
    func openDirectory() async {
        guard let dir = chooseDirectory(prompt: t("project.open")) else { return }
        do {
            let project: Project
            if Project.isProjectDir(dir) {
                guard allow(dir) else { return }
                project = try await open(dir)
            } else {
                let alert = NSAlert()
                alert.messageText = t("project.initTitle")
                alert.informativeText = t("project.initMessage", ["name": dir.lastPathComponent])
                alert.addButton(withTitle: t("project.initCreate"))
                alert.addButton(withTitle: t("common.cancel"))
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                project = await registry.add(try Project.initProject(at: dir, name: dir.lastPathComponent))
                _ = allow(project.root)
            }
            await sync(activate: project.info.id)
        } catch {
            toasts.show(errorText(error), isError: true, seconds: 5)
        }
    }

    /// Projekt se stejným ID jako už otevřený se neotevře; uživatel se to dozví.
    private func open(_ dir: URL) async throws -> Project {
        let project = try await register(dir)
        let path = project.root.path
        if path != dir.standardizedFileURL.path {
            toasts.show(t("project.sameIDOpen", ["path": path]), isError: true, seconds: 8)
        }
        return project
    }

    /// Uložená tajemství patří k ID projektu. Jiný adresář se stejným ID je dostane jen po potvrzení,
    /// dokud na původním místě projekt se stejným ID existuje.
    private func allow(_ dir: URL) -> Bool {
        guard let id = Project.id(at: dir) else { return true }  // chybu ohlásí otevření
        var bindings = UserDefaults.standard.dictionary(forKey: Self.bindingsKey) as? [String: String] ?? [:]
        let path = dir.standardizedFileURL.path
        if let bound = bindings[id], bound != path, Project.id(at: URL(fileURLWithPath: bound)) == id {
            let alert = NSAlert()
            alert.messageText = t("project.trustTitle")
            alert.informativeText = t("project.trustMessage", ["path": bound])
            alert.addButton(withTitle: t("common.cancel"))
            alert.addButton(withTitle: t("project.trustOpen")).hasDestructiveAction = true
            guard alert.runModal() == .alertSecondButtonReturn else { return false }
        }
        bindings[id] = path
        UserDefaults.standard.set(bindings, forKey: Self.bindingsKey)
        return true
    }

    func close(_ id: String) async {
        watcher?.remove(id: id)
        watched.remove(id)
        try? await registry.close(id)
        workspace.update {
            $0.expanded[id] = nil
            $0.tabs[id] = nil
            $0.activeTab[id] = nil
        }
        await sync(activate: nil)
    }

    func project(_ id: String) async throws -> Project {
        try await registry.project(id)
    }

    /// Znovu načte seznam (např. po změně názvu projektu).
    func reload() async { await sync(activate: nil) }

    /// Načte seznam z registru, zapíše cesty do workspace; neplatný aktivní projekt nahradí prvním.
    private func sync(activate id: String?) async {
        list = await registry.list()
        for info in list where !watched.contains(info.id) {
            watcher?.add(id: info.id, root: URL(fileURLWithPath: info.path))
            watched.insert(info.id)
        }
        let paths = await registry.paths()
        unavailable.removeAll(where: paths.contains)
        workspace.update { ws in
            ws.projects = paths + unavailable
            if let id { ws.activeProject = id }
            if !list.contains(where: { $0.id == ws.activeProject }) { ws.activeProject = list.first?.id ?? "" }
        }
    }

    /// Změna `minorrest.yaml` (nebo neznámý rozsah) → znovu načíst konfiguraci a seznam; pak strom.
    private func diskChanged(_ id: String, _ rels: [String]?) async {
        guard let project = try? await registry.project(id) else { return }
        if rels?.contains(ProjectFormat.projectFile) ?? true {
            do {
                try project.reloadConfig()
            } catch {
                let reason = error.localizedDescription
                AppLog.app.error(
                    "konfigurace projektu \(id, privacy: .public) nelze načíst: \(reason, privacy: .public)")
            }
            list = await registry.list()
        }
        onDiskChange?(id, rels)
    }
}
