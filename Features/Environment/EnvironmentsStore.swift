import Foundation
import Observation

/// Prostředí projektů, aktivní prostředí (ve workspace), globální proměnné a hlavičky. Seznamy jsou bez hodnot
/// tajných proměnných; ty se čtou z Keychain až při odeslání (mimo hlavní vlákno – macOS se může ptát).
@MainActor @Observable
final class EnvironmentsStore {
    private(set) var lists: [String: [EnvironmentConfig]] = [:]
    private(set) var globals = GlobalsFile()

    @ObservationIgnored let secrets: SecretStore = Secrets()
    @ObservationIgnored private let workspace: WorkspaceStore
    @ObservationIgnored private let projects: ProjectsStore
    @ObservationIgnored private let toasts: ToastCenter

    init(workspace: WorkspaceStore, projects: ProjectsStore, toasts: ToastCenter) {
        self.workspace = workspace
        self.projects = projects
        self.toasts = toasts
        loadGlobals()
    }

    func environments(_ projectID: String) -> [EnvironmentConfig] { lists[projectID] ?? [] }

    /// Aktivní prostředí; ID, které v seznamu není (smazané soubor), = žádné.
    func active(_ projectID: String) -> EnvironmentConfig? {
        guard let id = workspace.ws.activeEnvironment[projectID] else { return nil }
        return environments(projectID).first { $0.id == id }
    }

    func select(_ projectID: String, _ envID: String?) {
        workspace.update { $0.activeEnvironment[projectID] = envID }
    }

    func load(_ projectID: String) async {
        guard let project = try? await projects.project(projectID) else { return }
        do {
            lists[projectID] = try await Task.detached { try project.listEnvironments() }.value
        } catch {
            toasts.show(errorText(error), isError: true)
        }
    }

    func loadGlobals() {
        do {
            globals = try Globals.load(from: workspace.directory)
        } catch {
            AppLog.app.error("globals.yaml nelze načíst: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Soubor v `environments/` změněný zvenku (nebo neznámý rozsah) → znovu načíst seznam.
    func diskChanged(_ projectID: String, _ rels: [String]?) async {
        let prefix = ProjectFormat.environmentDir + "/"
        guard rels?.contains(where: { $0.hasPrefix(prefix) }) ?? true else { return }
        await load(projectID)
    }

    func projectClosed(_ projectID: String) {
        lists[projectID] = nil
        workspace.update { $0.activeEnvironment[projectID] = nil }
    }

    /// Aktivní prostředí a globální úroveň s hodnotami z Keychain (pro `Prepare`).
    func levelsForSend(_ projectID: String) async throws -> (environment: EnvironmentConfig, globals: GlobalsFile) {
        // Hned po startu se seznam ještě načítá, request by odešel bez proměnných prostředí.
        if lists[projectID] == nil { await load(projectID) }
        let env = active(projectID)
        let globals = globals
        let secrets = secrets
        let project = try await projects.project(projectID)
        return try await Task.detached {
            (
                try env.map { try project.fillingSecrets($0, secrets: secrets) } ?? EnvironmentConfig(),
                try Globals.fill(globals, secrets: secrets)
            )
        }.value
    }

    // MARK: - Okno nastavení úrovní

    /// Obsah úrovně s tajnými hodnotami z Keychain a u složky konfigurace nadřazených složek.
    func loadLevel(_ projectID: String, _ target: ScopeTarget) async throws -> (ScopeLevel, [PrepareFolder]) {
        let project = try await projects.project(projectID)
        let secrets = secrets
        let dir = workspace.directory
        return try await Task.detached {
            switch target {
            case .global:
                let cur = try Globals.fill(try Globals.load(from: dir), secrets: secrets)
                return (ScopeLevel(vars: cur.vars, headers: cur.headers), [])
            case .project:
                let cur = project.config
                return (
                    ScopeLevel(
                        name: cur.name, description: cur.description, vars: cur.vars, headers: cur.headers,
                        auth: cur.auth, settings: cur.settings, ignoreResponsesInGit: cur.ignoreResponsesInGit), []
                )
            case .environment(let id):
                guard let env = try project.listEnvironments().first(where: { $0.id == id }) else {
                    throw CoreError(.notFound, id)
                }
                let cur = try project.fillingSecrets(env, secrets: secrets)
                return (ScopeLevel(name: cur.name, vars: cur.vars, headers: cur.headers), [])
            case .folder(let rel, _):
                let cur = try project.loadFolderConfig(rel)
                return (
                    ScopeLevel(vars: cur.vars, headers: cur.headers, auth: cur.auth), try project.folderChain(rel)
                )
            }
        }.value
    }

    /// Uloží změněné úrovně a smaže odebraná prostředí. Po chybě lze uložení opakovat.
    func saveLevels(_ projectID: String, changes: [ScopeTarget: ScopeLevel], deletedEnvironments: [String])
        async throws {
        let project = try await projects.project(projectID)
        let secrets = secrets
        let dir = workspace.directory
        let result = await Task.detached {
            // Chyba v názvu se musí poznat dřív, než se něco smaže nebo zapíše.
            for (target, level) in changes where target.hasName { _ = try Project.cleanName(level.name) }
            for id in deletedEnvironments {
                do {
                    try project.deleteEnvironment(id: id, secrets: secrets)
                } catch let error as CoreError where error.code == .notFound {
                    continue  // smazané předchozím pokusem nebo zvenku
                }
            }
            for (target, level) in changes {
                try Self.save(level, to: target, project: project, globals: dir, secrets: secrets)
            }
        }.result
        await load(projectID)  // i po chybě, část změn už může být zapsaná
        loadGlobals()
        try result.get()
    }

    nonisolated private static func save(
        _ level: ScopeLevel, to target: ScopeTarget, project: Project, globals dir: URL, secrets: SecretStore
    ) throws {
        switch target {
        case .global:
            try Globals.save(GlobalsFile(vars: level.vars, headers: level.headers), to: dir, secrets: secrets)
        case .project:
            var cur = project.config
            (cur.name, cur.description) = (level.name, level.description)
            (cur.vars, cur.headers, cur.auth) = (level.vars, level.headers, level.auth)
            (cur.settings, cur.ignoreResponsesInGit) = (level.settings, level.ignoreResponsesInGit)
            try project.saveConfig(cur)
        case .environment(let id):
            try project.saveEnvironment(
                EnvironmentConfig(id: id, name: level.name, vars: level.vars, headers: level.headers),
                secrets: secrets)
        case .folder(let rel, _):
            var cur = try project.loadFolderConfig(rel)
            (cur.vars, cur.headers, cur.auth) = (level.vars, level.headers, level.auth)
            try project.saveFolderConfig(rel, cur)
        }
    }
}

/// Úroveň nastavení. Bližší requestu má přednost: globální → projekt → prostředí → složka → request.
nonisolated enum ScopeTarget: Hashable, Sendable {
    case global
    case project
    case environment(id: String)
    case folder(rel: String, name: String)

    var hasAuth: Bool {
        switch self {
        case .project, .folder: true
        case .global, .environment: false
        }
    }

    var hasName: Bool {
        switch self {
        case .project, .environment: true
        case .global, .folder: false
        }
    }
}

/// Upravovaný obsah úrovně, nepoužitá pole zůstávají prázdná (`ScopeTarget`).
nonisolated struct ScopeLevel: Equatable, Sendable {
    var name = ""
    var description = ""
    var vars: [Var] = []
    var headers: [KeyValue] = []
    var auth = Auth()
    var settings = HTTPSettings()
    var ignoreResponsesInGit = false

    /// Bez prázdných řádků.
    var cleaned: ScopeLevel {
        var out = self
        out.vars = vars.filter { !$0.name.isEmpty }
        out.headers = headers.filter { !$0.name.isEmpty }
        out.name = name.trimmingCharacters(in: .whitespaces)
        return out
    }
}
