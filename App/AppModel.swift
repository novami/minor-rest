import MinorUpdater
import Observation
import SwiftUI

/// Sdílený stav okna (aplikace má jedno hlavní okno, menu volá akce přímo).
@MainActor @Observable
final class AppModel {
    let toasts = ToastCenter()
    let workspace = WorkspaceStore()
    let settings: SettingsStore
    let projects: ProjectsStore
    let tree: TreeStore
    let tabs: TabsStore
    let runs: RunStore
    let environments: EnvironmentsStore
    let vars: VarsStore
    let updater = Updater()
    var showNewProject = false
    /// Otevřené okno nastavení úrovní a úroveň vybraná při otevření.
    var scopeSettings: ScopeTarget?
    var importSession: ImportSession?

    /// Otevřený dialog se při ukončení na uložení neptá, neuložené záložky ano.
    private func confirmRestart() -> Bool {
        var reasons: [String] = []
        if runs.isSending { reasons.append(t("updates.restartEnds")) }
        if showNewProject || scopeSettings != nil || importSession != nil {
            reasons.append(t("updates.restartDiscards"))
        }
        guard !reasons.isEmpty else { return true }
        let alert = NSAlert()
        alert.messageText = t("updates.restartQuestion")
        alert.informativeText = reasons.joined(separator: " ")
        alert.addButton(withTitle: t("updates.restartAndUpdate"))
        alert.addButton(withTitle: t("common.cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    init() {
        settings = SettingsStore(directory: workspace.directory)
        projects = ProjectsStore(workspace: workspace, toasts: toasts)
        tree = TreeStore(workspace: workspace, projects: projects, toasts: toasts)
        tabs = TabsStore(workspace: workspace, projects: projects, toasts: toasts)
        environments = EnvironmentsStore(workspace: workspace, projects: projects, toasts: toasts)
        vars = VarsStore(projects: projects, tabs: tabs, environments: environments)
        runs = RunStore(
            projects: projects, environments: environments, vars: vars, toasts: toasts, settings: settings,
            appDir: workspace.directory)
        // Unsaved tabs are asked about when the app quits.
        updater.confirmRestart = { [unowned self] in confirmRestart() }
        projects.onDiskChange = { [tree, tabs, environments, vars] id, rels in
            tree.diskChanged(id)
            vars.invalidate()
            Task { await environments.diskChanged(id, rels) }
            Task { await tabs.changedOnDisk(id, rels) }
        }
        tree.onLoaded = { [tabs] id, root in await tabs.treeLoaded(id, root) }
        tree.onSettings = { [unowned self] rel, name in openScopeSettings(.folder(rel: rel, name: name)) }
        tree.onCopyCurl = { [unowned self] rel in
            let pid = projects.activeID
            Task {
                guard let project = try? await projects.project(pid), let req = try? project.loadRequest(rel) else {
                    return
                }
                let copy = settings.value.copy
                await runs.copyCurl(pid, rel, req, mask: copy.maskSecrets)
            }
        }
        tree.onOpen = { [tabs] rel in await tabs.open(rel) }
        tabs.onSaved = { [tree] in await tree.reload() }
        tabs.onClosed = { [runs] open in runs.prune(keeping: open) }
        tabs.treeRoot = { [tree] in tree.root }
    }

    /// Viditelnost sidebaru (uložená ve workspace).
    var columnVisibility: NavigationSplitViewVisibility {
        get { workspace.ws.sidebarHidden ? .detailOnly : .all }
        set { workspace.update { $0.sidebarHidden = newValue == .detailOnly } }
    }

    func toggleSidebar() {
        columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly
    }

    /// Odeslání aktivního tabu (⌘↩, tlačítko Odeslat).
    func send() {
        guard let tab = tabs.active else { return }
        Task { await runs.send(tab) }
    }

    /// Zrušení běhu aktivního tabu (⌘.).
    func cancelRun() {
        guard let tab = tabs.active else { return }
        Task { await runs.cancel(tab.id) }
    }

    /// Zavře projekt; neuložené taby projektu se nejdřív nabídnou k uložení.
    func closeProject(_ id: String) async {
        guard let par = projects.list.first(where: { $0.id == id }),
            await tabs.confirmCloseProject(id, name: par.name)
        else { return }
        await projects.close(id)
        environments.projectClosed(id)
        vars.projectClosed(id)
    }

    /// Nastavení aktivního prostředí (⌘E, toolbar), bez prostředí nastavení projektu.
    func openEnvironments() {
        let env = environments.active(projects.activeID) ?? environments.environments(projects.activeID).first
        openScopeSettings(env.map { .environment(id: $0.id) } ?? .project)
    }

    /// Okno nastavení úrovní; bez aktivního projektu nic.
    func openScopeSettings(_ target: ScopeTarget) {
        if projects.active != nil { scopeSettings = target }
    }

    /// Průvodce importem OpenAPI / Swagger; `file` (drop do okna) rovnou načte.
    func startImport(file: URL? = nil) {
        let session = ImportSession(location: settings.value.general.projectsDirectory)
        importSession = session
        if let file { Task { await session.load(file) } }
    }

    /// Uloží odpověď aktivního tabu jako další verzi (⌘⇧S).
    func saveResponse() {
        guard let tab = tabs.active else { return }
        Task {
            if let version = await runs.saveResponse(tab.id, projectID: tab.projectID, requestID: tab.draft.id) {
                toasts.show(t("versions.saved", ["n": String(version)]))
            }
        }
    }

    /// cURL aktivního tabu do schránky (⌘⇧C).
    func copyCurl() {
        guard let tab = tabs.active else { return }
        Task { await runs.copyCurl(tab.projectID, tab.rel, tab.draft, mask: settings.value.copy.maskSecrets) }
    }
}

@MainActor @Observable
final class ToastCenter {
    struct Toast: Identifiable {
        let id = UUID()
        let text: String
        let isError: Bool
    }

    private(set) var items: [Toast] = []

    func show(_ text: String, isError: Bool = false, seconds: Double = 3) {
        let toast = Toast(text: text, isError: isError)
        items.append(toast)
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            items.removeAll { $0.id == toast.id }
        }
    }
}
