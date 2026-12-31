import Foundation

/// Otevřený projekt na disku. Operace jsou serializované zámkem; adresace přes `rel` (PLAN 2.2).
nonisolated final class Project: @unchecked Sendable {
    typealias Trash = @Sendable (URL) throws -> Void

    /// Přesun do Koše (testy ho nahrazují přesunem do dočasného adresáře).
    static let systemTrash: Trash = { url in
        #if DEBUG
            // `--debug-trash <složka>`: zkouška klikáním neplní uživatelův Koš.
            let args = ProcessInfo.processInfo.arguments
            if let flag = args.firstIndex(of: "--debug-trash"), args.indices.contains(flag + 1) {
                let trash = URL(fileURLWithPath: args[flag + 1])
                return try FileManager.default.moveItem(at: url, to: trash.appending(path: url.lastPathComponent))
            }
        #endif
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    static let gitignoreResponses = ProjectFormat.responsesDir + "/"
    static let defaultCopySuffix = " kopie"

    let root: URL
    let trash: Trash
    let lock = NSLock()
    var cfg: ProjectConfig
    let readOnly: Bool
    /// Úložiště tajemství requestů; testy ho nahrazují pamětí.
    nonisolated(unsafe) var secrets: SecretStore = Secrets()

    init(root: URL, config: ProjectConfig, trash: @escaping Trash) {
        self.root = root.standardizedFileURL
        self.cfg = config
        self.trash = trash
        self.readOnly = config.formatVersion > ProjectFormat.version
    }

    func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    // MARK: - Založení a otevření

    /// Založí projekt v novém podadresáři `parentDir/<slug názvu>`.
    static func create(name: String, in parentDir: URL, trash: @escaping Trash = systemTrash) throws -> Project {
        let name = try cleanName(name)
        try FileIO.createDirectory(parentDir, intermediate: true)
        let taken = try FileIO.takenNames(in: parentDir)
        let root = parentDir.appending(path: Slug.unique(Slug.make(name)) { taken.contains($0) })
        try FileIO.createDirectory(root)
        return try initProject(at: root, name: name, trash: trash)
    }

    /// Založí projekt v existujícím adresáři.
    static func initProject(at root: URL, name: String, trash: @escaping Trash = systemTrash) throws -> Project {
        let name = try cleanName(name)
        let file = root.appending(path: ProjectFormat.projectFile)
        if FileIO.exists(file) { throw CoreError(.projectInvalid, "already exists: \(root.path)") }
        let cfg = ProjectConfig(
            formatVersion: ProjectFormat.version, id: ULID.make(), name: name,
            auth: Auth(type: AuthType.none), ignoreResponsesInGit: true)
        try FileIO.writeYAML(cfg, to: file)
        try syncGitignore(root: root, ignore: true)
        return Project(root: root, config: cfg, trash: trash)
    }

    static func isProjectDir(_ root: URL) -> Bool {
        FileIO.exists(root.appending(path: ProjectFormat.projectFile))
    }

    /// ID projektu v adresáři; `nil`, když tam čitelný projekt není.
    static func id(at root: URL) -> String? {
        let cfg: ProjectConfig? = try? FileIO.readYAML(from: root.appending(path: ProjectFormat.projectFile))
        return cfg.flatMap { $0.id.isEmpty ? nil : $0.id }
    }

    /// ID z YAML (i cizího projektu) se skládá do cesty jaru a účtu Keychainu: nesmí opustit adresář
    /// ani zasáhnout do jiného jmenného prostoru tajemství.
    static func isSafeID(_ id: String) -> Bool {
        !id.contains("/") && !id.contains("\\") && !id.contains("..")
            && !["global", "oauth", "req", "folder", "proj"].contains(id.lowercased())
    }

    static func open(_ root: URL, trash: @escaping Trash = systemTrash) throws -> Project {
        let cfg: ProjectConfig
        do {
            cfg = try FileIO.readYAML(from: root.appending(path: ProjectFormat.projectFile))
        } catch let elem as CoreError where elem.code == .notFound {
            throw CoreError(.projectInvalid, elem.detail)
        }
        if cfg.id.isEmpty { throw CoreError(.projectInvalid, "missing id") }
        if !isSafeID(cfg.id) { throw CoreError(.projectInvalid, "invalid id") }
        let project = Project(root: root, config: cfg, trash: trash)
        project.cfg = ((try? cfg.fillingSecrets(project.secrets)) ?? cfg).movingTokens()
        return project
    }

    // MARK: - Konfigurace

    var info: ProjectInfo {
        locked { ProjectInfo(id: cfg.id, name: cfg.name, path: root.path, readOnly: readOnly) }
    }

    var config: ProjectConfig { locked { cfg } }

    /// Uloží konfiguraci (ID a formatVersion zůstanou) a srovná `.gitignore`.
    func saveConfig(_ config: ProjectConfig) throws {
        try locked {
            try writable()
            var config = config
            config.id = cfg.id
            config.formatVersion = cfg.formatVersion
            config.auth.moveTokens(to: &config.headers)
            let file = root.appending(path: ProjectFormat.projectFile)
            let old = try? FileIO.readYAML(ProjectConfig.self, from: file)
            let marked = old.map { RequestSecrets.markedSlots(auth: $0.auth, headers: $0.headers, vars: $0.vars) }
            let stored = try config.storingSecrets(secrets, cleanup: .delete(slots: marked ?? []))
            try RequestSecrets.deleteRemovedHeaders(
                owner: "proj/\(cfg.id)", old: cfg.headers, new: stored.headers, secrets: secrets)
            try RequestSecrets.deleteRemovedVars(
                owner: "proj/\(cfg.id)", old: cfg.vars, new: stored.vars, secrets: secrets)
            try RequestSecrets.deleteMovedAuth(
                owner: "proj/\(cfg.id)", old: old?.auth ?? Auth(), new: stored.auth, secrets: secrets)
            try FileIO.writeYAML(stored, to: file)
            cfg = try FileIO.readYAML(ProjectConfig.self, from: file).fillingSecrets(secrets)
            try Self.syncGitignore(root: root, ignore: config.ignoreResponsesInGit)
        }
    }

    /// Znovu načte `minorrest.yaml` (změna zvenku); ID se nemění.
    func reloadConfig() throws {
        try locked {
            var fresh: ProjectConfig = try FileIO.readYAML(from: root.appending(path: ProjectFormat.projectFile))
            fresh.id = cfg.id
            cfg = ((try? fresh.fillingSecrets(secrets)) ?? fresh).movingTokens()
        }
    }

    // MARK: - Cesty

    func url(_ rel: String) throws -> URL {
        guard RelPath.isValid(rel) else { throw CoreError(.pathInvalid, rel) }
        return rel.isEmpty ? root : root.appending(path: rel)
    }

    /// Absolutní cesta položky.
    func absoluteURL(_ rel: String) throws -> URL { try url(rel) }

    /// Odkaz na soubor pro YAML: uvnitř projektu relativní (s `/`), jinak absolutní; symlinky se rozvinou.
    func fileRef(_ path: String) -> String {
        let path = path.nfc
        let base = FileIO.realPath(root.path)
        let target = FileIO.realPath(path)
        guard target.hasPrefix(base + "/") else { return path }
        return String(target.dropFirst(base.count + 1))
    }

    func writable() throws {
        if readOnly { throw CoreError(.projectReadOnly, root.path) }
    }

    static func cleanName(_ name: String) throws -> String {
        let name = name.nfc.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { throw CoreError(.nameEmpty) }
        return name
    }

    /// Přidá nebo odebere řádek `.responses/` v `.gitignore` projektu.
    static func syncGitignore(root: URL, ignore: Bool) throws {
        let file = root.appending(path: ".gitignore")
        var text = ""
        if FileIO.exists(file) {
            do { text = try String(contentsOf: file, encoding: .utf8) } catch { throw FileIO.error(error) }
        }
        var lines = text.isEmpty ? [] : text.trimmingTrailingNewlines().components(separatedBy: "\n")
        let found = lines.firstIndex { $0.trimmingCharacters(in: .whitespaces) == gitignoreResponses }
        switch (ignore, found) {
        case (true, nil): lines.append(gitignoreResponses)
        case (false, let i?): lines.remove(at: i)
        default: return
        }
        try FileIO.writeAtomic(Data((lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n").utf8), to: file)
    }
}

nonisolated extension ProjectConfig {
    /// Bearer a API klíč převedené na hlavičky.
    func movingTokens() -> ProjectConfig {
        var out = self
        out.auth.moveTokens(to: &out.headers)
        return out
    }
}

nonisolated extension String {
    func trimmingTrailingNewlines() -> String {
        var str = self
        while str.hasSuffix("\n") { str.removeLast() }
        return str
    }
}
