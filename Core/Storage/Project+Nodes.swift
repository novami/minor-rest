import Foundation

nonisolated extension Project {
    // MARK: - Vytvoření

    func createFolder(parent: String, name: String) throws -> TreeNode {
        try create(parent: parent, name: name, kind: .folder)
    }

    /// Nový request (GET, prázdná URL) na konci sourozenců.
    func createRequest(parent: String, name: String) throws -> TreeNode {
        try create(parent: parent, name: name, kind: .request)
    }

    private func create(parent: String, name: String, kind: TreeNode.Kind) throws -> TreeNode {
        try locked {
            try writable()
            let name = try Self.cleanName(name)
            try requireFolder(parent)
            let rel = try freeRel(parent: parent, slug: Slug.make(name), kind: kind)
            let seq = (try siblings(parent, kind: kind).map(\.seq).max() ?? 0) + 1
            let target = try url(rel)
            if kind == .folder {
                try FileIO.createDirectory(target)
                try FileIO.writeYAML(
                    FolderConfig(name: name, seq: max(seq, 1), auth: Auth(type: AuthType.inherit)),
                    to: target.appending(path: ProjectFormat.folderFile))
            } else {
                var res = Request.new(id: ULID.make(), name: name)
                res.seq = max(seq, 1)
                try FileIO.writeYAML(res, to: target)
            }
            return try node(rel, deep: false)
        }
    }

    // MARK: - Requesty a konfigurace složek

    func loadRequest(_ rel: String) throws -> Request {
        try locked {
            var res = try FileIO.readYAML(Request.self, from: try requestURL(rel))
                .fillingSecrets(secrets, projectID: cfg.id)
            res.auth.moveTokens(to: &res.headers)
            return res
        }
    }

    /// Uloží obsah requestu; ID, název a pořadí zůstanou z disku (identitu drží strom).
    func saveRequest(_ rel: String, _ request: Request) throws {
        try locked {
            try writable()
            let file = try requestURL(rel)
            guard FileIO.exists(file) else { throw CoreError(.notFound, rel) }
            var res = request
            res.auth.moveTokens(to: &res.headers)
            var oldAuth = Auth()
            var oldVars: [Var] = []
            var oldHeaders: [KeyValue] = []
            if let current = try? FileIO.readYAML(Request.self, from: file) {
                res.id = current.id
                res.name = current.name
                res.seq = current.seq
                oldAuth = current.auth
                oldVars = current.vars
                oldHeaders = current.headers
            }
            let marked = RequestSecrets.markedSlots(auth: oldAuth, headers: oldHeaders, vars: oldVars)
            let stored = try res.storingSecrets(secrets, projectID: cfg.id, cleanup: .delete(slots: marked))
            let owner = RequestSecrets.owner(cfg.id, "req", res.id)
            try RequestSecrets.deleteRemovedHeaders(
                owner: owner, old: oldHeaders, new: stored.headers, secrets: secrets)
            try RequestSecrets.deleteRemovedVars(owner: owner, old: oldVars, new: stored.vars, secrets: secrets)
            try RequestSecrets.deleteMovedAuth(owner: owner, old: oldAuth, new: stored.auth, secrets: secrets)
            try FileIO.writeYAML(stored, to: file)
        }
    }

    /// Jednorázově přesune literály tajných hodnot ze všech requestů projektu do Keychainu.
    /// `claimLegacy` jen u projektů známých před navázáním účtů na ID projektu (`ProjectsStore`).
    func migrateSecrets(claimLegacy: Bool = false) {
        locked {
            for file in requestFiles(in: root) {
                guard let res = try? FileIO.readYAML(Request.self, from: file), !res.id.isEmpty else { continue }
                if claimLegacy { try? res.claimingLegacySecrets(secrets, projectID: cfg.id) }
                guard let stored = try? res.storingSecrets(secrets, projectID: cfg.id, cleanup: .keep),
                    stored != res
                else { continue }
                try? FileIO.writeYAML(stored, to: file)
            }
            for file in folderFiles(in: root) {
                guard let res = try? FileIO.readYAML(FolderConfig.self, from: file) else { continue }
                if claimLegacy { try? res.claimingLegacySecrets(secrets, projectID: cfg.id) }
                guard let stored = try? res.storingSecrets(secrets, projectID: cfg.id, cleanup: .keep),
                    stored != res
                else { continue }
                try? FileIO.writeYAML(stored, to: file)
            }
            if let cur = try? FileIO.readYAML(
                ProjectConfig.self, from: root.appending(path: ProjectFormat.projectFile)),
                let stored = try? cur.storingSecrets(secrets, cleanup: .keep), stored != cur {
                try? FileIO.writeYAML(stored, to: root.appending(path: ProjectFormat.projectFile))
            }
        }
    }

    func loadFolderConfig(_ rel: String) throws -> FolderConfig {
        try locked {
            var res = try FileIO.readYAML(FolderConfig.self, from: try folderFile(rel))
                .fillingSecrets(secrets, projectID: cfg.id)
            res.auth.moveTokens(to: &res.headers)
            return res
        }
    }

    func saveFolderConfig(_ rel: String, _ config: FolderConfig) throws {
        try locked {
            try writable()
            let file = try folderFile(rel)
            guard FileIO.exists(file) else { throw CoreError(.notFound, rel) }
            let old = try? FileIO.readYAML(FolderConfig.self, from: file)
            var config = config
            if config.id.isEmpty { config.id = old?.id ?? "" }
            config.auth.moveTokens(to: &config.headers)
            let marked = old.map { RequestSecrets.markedSlots(auth: $0.auth, headers: $0.headers, vars: $0.vars) }
            let stored = try config.storingSecrets(
                secrets, projectID: cfg.id, cleanup: .delete(slots: marked ?? []))
            if let old, !old.id.isEmpty {
                let owner = RequestSecrets.owner(cfg.id, "folder", old.id)
                try RequestSecrets.deleteRemovedHeaders(
                    owner: owner, old: old.headers, new: stored.headers, secrets: secrets)
                try RequestSecrets.deleteRemovedVars(owner: owner, old: old.vars, new: stored.vars, secrets: secrets)
                try RequestSecrets.deleteMovedAuth(owner: owner, old: old.auth, new: stored.auth, secrets: secrets)
            }
            try FileIO.writeYAML(stored, to: file)
        }
    }

    // MARK: - Přejmenování, přesun, duplikace, smazání

    /// Změní název a přejmenuje soubor/adresář na nový slug; vrací uzel s novým `rel`.
    func rename(_ rel: String, to newName: String) throws -> TreeNode {
        try locked {
            try writable()
            let name = try Self.cleanName(newName)
            try requireNode(rel)
            try update(rel) { num, _ in num = name }
            let newRel = try freeRel(
                parent: RelPath.parent(rel), slug: Slug.make(name), kind: RelPath.kind(rel),
                self: RelPath.slug(rel))
            try move(from: rel, to: newRel)
            return try node(newRel, deep: true)
        }
    }

    /// Přesune položku do složky `target` na pozici `index` mezi sourozenci stejného druhu.
    func move(_ rel: String, to target: String, index: Int) throws -> TreeNode {
        try move([rel], to: target, index: index)[0]
    }

    /// Přesune položky stejného druhu najednou. V cíli zůstanou za sebou v pořadí `rels` od pozice `index`
    /// (počítáno mezi ostatními sourozenci). Vše se ověří před prvním přesunem.
    func move(_ rels: [String], to target: String, index: Int) throws -> [TreeNode] {
        try locked {
            try writable()
            try requireFolder(target)
            guard let first = rels.first else { return [] }
            let kind = RelPath.kind(first)
            for rel in rels {
                try requireNode(rel)
                if RelPath.kind(rel) != kind { throw CoreError(.pathInvalid, rel) }
                if kind == .folder && (target == rel || target.hasPrefix(rel + "/")) {
                    throw CoreError(.moveIntoSelf, rel)
                }
            }
            var moved: [String] = []
            var oldParents: Set<String> = []
            for rel in rels {
                let oldParent = RelPath.parent(rel)
                var newRel = rel
                if oldParent != target {
                    newRel = try freeRel(parent: target, slug: RelPath.slug(rel), kind: kind)
                    try move(from: rel, to: newRel)
                    oldParents.insert(oldParent)
                }
                moved.append(newRel)
            }
            for parent in oldParents { try renumber(parent, kind: kind) }
            try renumber(target, kind: kind, place: moved, at: index)
            return try moved.map { try node($0, deep: true) }
        }
    }

    /// Jednorázově přeřadí přímý obsah složky (`""` = kořen) a pořadí uloží do `seq`. Podle názvu
    /// se řadí podsložky i requesty (každé zvlášť), podle metody jen requesty.
    func sort(_ folder: String, by key: SortKey) throws {
        try locked {
            try writable()
            try requireFolder(folder)
            if key == .name { try writeOrder(key.sorted(try siblings(folder, kind: .folder))) }
            try writeOrder(key.sorted(try siblings(folder, kind: .request)))
        }
    }

    /// Kopie hned za originálem s názvem `<název><přípona>` a novými ID requestů.
    func duplicate(_ rel: String, copySuffix: String = "") throws -> TreeNode {
        try locked {
            try writable()
            try requireNode(rel)
            let kind = RelPath.kind(rel)
            let parent = RelPath.parent(rel)
            let name = try node(rel, deep: false).name + (copySuffix.isEmpty ? Self.defaultCopySuffix : copySuffix)
            let newRel = try freeRel(parent: parent, slug: Slug.make(name), kind: kind)
            let src = try url(rel)
            let dst = try url(newRel)
            if kind == .request {
                var res = try FileIO.readYAML(Request.self, from: src).fillingSecrets(secrets, projectID: cfg.id)
                res.id = ULID.make()
                res.name = name
                try FileIO.writeYAML(res.storingSecrets(secrets, projectID: cfg.id), to: dst)
            } else {
                try copyFolder(src, to: dst, name: name)
            }
            let sibs = try siblings(parent, kind: kind)
            let index = (sibs.firstIndex { $0.rel == rel }).map { $0 + 1 } ?? sibs.count
            try renumber(parent, kind: kind, place: [newRel], at: index)
            return try node(newRel, deep: true)
        }
    }

    /// Přesune položku do Koše, včetně uložených odpovědí jejích requestů (pokud ID nepoužívá jiný request).
    func delete(_ rel: String) throws {
        try locked {
            try writable()
            try requireNode(rel)
            let target = try url(rel)
            let ids = requestIDs(in: target)
            do { try trash(target) } catch { throw CoreError(.trashFailed, error.localizedDescription) }
            let inUse = ids.isEmpty ? [] : Set(requestIDs(in: root))
            for id in ids where !inUse.contains(id) {
                let dir = root.appending(path: ProjectFormat.responsesDir)
                    .appending(path: Responses.safeName(id))
                guard FileIO.exists(dir) else { continue }
                do { try trash(dir) } catch { throw CoreError(.trashFailed, error.localizedDescription) }
            }
        }
    }

    // MARK: - Interní (volat se zámkem)

    func requestURL(_ rel: String) throws -> URL {
        guard RelPath.kind(rel) == .request else { throw CoreError(.pathInvalid, rel) }
        return try url(rel)
    }

    func folderFile(_ rel: String) throws -> URL {
        guard !rel.isEmpty, RelPath.kind(rel) == .folder else { throw CoreError(.pathInvalid, rel) }
        return try url(rel).appending(path: ProjectFormat.folderFile)
    }

    /// Kořen nebo existující složka.
    func requireFolder(_ rel: String) throws {
        if rel.isEmpty { return }
        guard FileIO.exists(try folderFile(rel)) else { throw CoreError(.notFound, rel) }
    }

    func requireNode(_ rel: String) throws {
        if rel.isEmpty { throw CoreError(.pathInvalid, "root") }
        if RelPath.kind(rel) == .folder { return try requireFolder(rel) }
        guard FileIO.exists(try url(rel)) else { throw CoreError(.notFound, rel) }
    }

    /// Volný `rel` pro slug v rodiči (`self` = vlastní současný slug, nepočítá se jako kolize).
    func freeRel(parent: String, slug: String, kind: TreeNode.Kind, self own: String = "") throws -> String {
        var taken = try FileIO.takenNames(in: try url(parent))
        taken.remove(own.lowercased())
        if parent.isEmpty { taken.insert(ProjectFormat.environmentDir) }
        return RelPath.join(parent, Slug.unique(slug) { taken.contains($0) } + RelPath.suffix(kind))
    }

    func move(from: String, to: String) throws {
        if from == to { return }
        guard Darwin.rename(try url(from).path, try url(to).path) == 0 else {
            throw FileIO.error(NSError(domain: NSPOSIXErrorDomain, code: Int(errno)))
        }
    }

    /// Upraví název nebo pořadí v souboru requestu / `_folder.yaml`.
    func update(_ rel: String, _ change: (inout String, inout Int) -> Void) throws {
        if RelPath.kind(rel) == .request {
            let file = try url(rel)
            var res: Request = try FileIO.readYAML(from: file)
            change(&res.name, &res.seq)
            try FileIO.writeYAML(res, to: file)
        } else {
            let file = try folderFile(rel)
            var cfg: FolderConfig = try FileIO.readYAML(from: file)
            change(&cfg.name, &cfg.seq)
            try FileIO.writeYAML(cfg, to: file)
        }
    }

    /// Přečísluje sourozence 1..n (volitelně s `place` vloženými od `index`), zapíše jen změněné.
    func renumber(_ parent: String, kind: TreeNode.Kind, place: [String] = [], at index: Int = 0) throws {
        var sibs = try siblings(parent, kind: kind)
        let placed = place.compactMap { rel in sibs.first { $0.rel == rel } }
        sibs.removeAll { place.contains($0.rel) }
        sibs.insert(contentsOf: placed, at: min(max(index, 0), sibs.count))
        try writeOrder(sibs)
    }

    private func writeOrder(_ nodes: [TreeNode]) throws {
        for (i, num) in nodes.enumerated() where num.error.isEmpty && num.seq != i + 1 {
            try update(num.rel) { _, seq in seq = i + 1 }
        }
    }

    private func copyFolder(_ src: URL, to dst: URL, name: String) throws {
        do { try FileIO.fm.copyItem(at: src, to: dst) } catch { throw FileIO.error(error) }
        let cfgFile = dst.appending(path: ProjectFormat.folderFile)
        var folder: FolderConfig = try FileIO.readYAML(from: cfgFile)
        folder.name = name
        try FileIO.writeYAML(folder, to: cfgFile)
        for file in folderFiles(in: dst) {
            guard let raw = try? FileIO.readYAML(FolderConfig.self, from: file), !raw.id.isEmpty,
                var res = try? raw.fillingSecrets(secrets, projectID: cfg.id)
            else { continue }
            res.id = ULID.make()
            try FileIO.writeYAML(res.storingSecrets(secrets, projectID: cfg.id), to: file)
        }
        for file in requestFiles(in: dst) {
            // poškozený nech být
            guard var res = try? FileIO.readYAML(Request.self, from: file).fillingSecrets(secrets, projectID: cfg.id)
            else { continue }
            res.id = ULID.make()
            try FileIO.writeYAML(res.storingSecrets(secrets, projectID: cfg.id), to: file)
        }
    }

    private func folderFiles(in url: URL) -> [URL] {
        guard let elem = FileIO.fm.enumerator(at: url, includingPropertiesForKeys: nil) else { return [] }
        return elem.compactMap { $0 as? URL }.filter { $0.lastPathComponent == ProjectFormat.folderFile }
    }

    private func requestFiles(in url: URL) -> [URL] {
        if !FileIO.isDirectory(url) { return url.lastPathComponent.hasSuffix(ProjectFormat.requestSuffix) ? [url] : [] }
        guard let elem = FileIO.fm.enumerator(at: url, includingPropertiesForKeys: nil) else { return [] }
        return elem.compactMap { $0 as? URL }.filter { $0.lastPathComponent.hasSuffix(ProjectFormat.requestSuffix) }
    }

    private func requestIDs(in url: URL) -> [String] {
        requestFiles(in: url).compactMap { file in
            guard let res = try? FileIO.readYAML(Request.self, from: file), !res.id.isEmpty else { return nil }
            return res.id
        }
    }
}
