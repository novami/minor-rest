import AppKit
import SwiftUI

/// Nastavení všech úrovní na jednom místě: vlevo úroveň (globální, projekt, prostředí, složky), vpravo její
/// proměnné, hlavičky, auth a HTTP (jen kde dávají smysl). Úrovně se načítají při prvním výběru, úpravy
/// se drží v konceptu a uloží se najednou.
struct ScopeSettingsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appFonts) private var fonts
    let initial: ScopeTarget

    private enum Tab: Hashable { case vars, headers, auth, http }

    @State private var tab: Tab = {
        switch DebugTools.scopeTab {
        case "headers": .headers
        case "auth": .auth
        case "http": .http
        default: .vars
        }
    }()
    @State private var selection: ScopeTarget?
    /// Prostředí v pořadí seznamu, včetně nových.
    @State private var environmentIDs: [String] = []
    @State private var deleted: [String] = []
    @State private var originals: [ScopeTarget: ScopeLevel] = [:]
    @State private var drafts: [ScopeTarget: ScopeLevel] = [:]
    @State private var parents: [ScopeTarget: [PrepareFolder]] = [:]
    @State private var readOnly = false
    @State private var reveal = false
    @State private var saving = false
    @State private var error: String?

    private var projectID: String { model.projects.activeID }
    private var target: ScopeTarget { selection ?? initial }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.lg) {
            HStack(alignment: .top, spacing: Metrics.lg) {
                sidebar.frame(width: 210)
                VStack(alignment: .leading, spacing: Metrics.lg) {
                    if drafts[target] != nil {
                        detail(Binding(get: { drafts[target] ?? ScopeLevel() }, set: { drafts[target] = $0 }))
                            .id(target)
                    } else {
                        ProgressView().opacity(error == nil ? 1 : 0)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }

            if let error { Text(error).foregroundStyle(.red).font(fonts.small).textSelection(.enabled) }
            HStack {
                Toggle(t("envs.reveal"), isOn: $reveal).toggleStyle(.checkbox)
                if readOnly { Text(t("project.readOnly")).foregroundStyle(.secondary) }
                Spacer()
                Button(t("common.cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(t("common.save")) { Task { await save() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(saving || (changes.isEmpty && deleted.isEmpty))
            }
        }
        .sheetFrame(.large)
        .task {
            environmentIDs = model.environments.environments(projectID).map(\.id)
            readOnly = (try? await model.projects.project(projectID))?.readOnly ?? false
            if selection == nil { selection = initial }
        }
        .task(id: selection) { if let selection { await load(selection) } }
    }

    // MARK: - Seznam úrovní

    private var sidebar: some View {
        VStack(spacing: Metrics.sm) {
            List(selection: $selection) {
                Label(t("scope.global"), systemImage: "globe").tag(ScopeTarget.global)
                Label(drafts[.project]?.name ?? model.projects.active?.name ?? "", systemImage: "shippingbox")
                    .lineLimit(1).tag(ScopeTarget.project)
                Section(t("envs.tab.envs")) {
                    ForEach(environmentIDs, id: \.self) { id in
                        Text(environmentName(id)).lineLimit(1).tag(ScopeTarget.environment(id: id))
                    }
                }
                if !folders.isEmpty {
                    Section(t("scope.folders")) {
                        ForEach(folders, id: \.node.rel) { item in
                            Label(item.node.name, systemImage: "folder").lineLimit(1)
                                .padding(.leading, CGFloat(item.depth) * Metrics.md)
                                .tag(ScopeTarget.folder(rel: item.node.rel, name: item.node.name))
                        }
                    }
                }
            }
            .listStyle(.bordered)
            HStack {
                Button(action: addEnvironment) { Image(systemName: "plus") }.iconHelp(t("envs.add"))
                Button(action: duplicateEnvironment) { Image(systemName: "plus.square.on.square") }
                    .iconHelp(t("envs.duplicate")).disabled(selectedEnvironment == nil || drafts[target] == nil)
                Button(action: removeEnvironment) { Image(systemName: "minus") }
                    .iconHelp(t("envs.delete")).disabled(selectedEnvironment == nil)
                Spacer()
            }
            .buttonStyle(.borderless)
        }
    }

    private var folders: [(node: TreeNode, depth: Int)] {
        func walk(_ nodes: [TreeNode], _ depth: Int) -> [(node: TreeNode, depth: Int)] {
            nodes.filter { $0.kind == .folder }.flatMap { [($0, depth)] + walk($0.children, depth + 1) }
        }
        return walk(model.tree.root?.children ?? [], 0)
    }

    private func environmentName(_ id: String) -> String {
        let saved = model.environments.environments(projectID).first { $0.id == id }?.name
        let name = drafts[.environment(id: id)]?.name ?? saved ?? ""
        return name.isEmpty ? t("envs.newName") : name
    }

    private var selectedEnvironment: String? {
        if case .environment(let id) = target { return id }
        return nil
    }

    /// ID se přidělí hned, aby opakované uložení po chybě nezaložilo prostředí podruhé.
    private func addEnvironment() { insert(ScopeLevel(name: t("envs.newName")), at: environmentIDs.count) }

    private func duplicateEnvironment() {
        guard let id = selectedEnvironment, var level = drafts[target], let i = environmentIDs.firstIndex(of: id)
        else { return }
        level.name = t("envs.copyName", ["name": level.name])
        insert(level, at: i + 1)
    }

    private func insert(_ level: ScopeLevel, at index: Int) {
        let id = ULID.make()
        drafts[.environment(id: id)] = level
        environmentIDs.insert(id, at: index)
        selection = .environment(id: id)
    }

    private func removeEnvironment() {
        guard let id = selectedEnvironment, let i = environmentIDs.firstIndex(of: id) else { return }
        environmentIDs.remove(at: i)
        let known = model.environments.environments(projectID).contains { $0.id == id }
        if known { deleted.append(id) }
        drafts[target] = nil
        originals[target] = nil
        let next = environmentIDs.isEmpty ? nil : environmentIDs[min(i, environmentIDs.count - 1)]
        selection = next.map { .environment(id: $0) } ?? .project
    }

    // MARK: - Obsah úrovně

    private var tabs: [(tab: Tab, title: String)] {
        var out: [(tab: Tab, title: String)] = [(.vars, t("scope.tab.vars")), (.headers, t("scope.tab.headers"))]
        if target.hasAuth { out.append((.auth, t("request.section.auth"))) }
        if target == .project { out.append((.http, t("scope.tab.http"))) }
        return out
    }

    /// Záložka, kterou úroveň nemá, se zobrazí jako proměnné a po návratu zůstane vybraná.
    private var shownTab: Tab { tabs.contains { $0.tab == tab } ? tab : .vars }

    @ViewBuilder
    private func detail(_ level: Binding<ScopeLevel>) -> some View {
        if selectedEnvironment != nil {
            TextField(t("envs.name"), text: level.name).textFieldStyle(.roundedBorder)
        }
        Picker("", selection: Binding(get: { shownTab }, set: { tab = $0 })) {
            ForEach(tabs, id: \.tab) { Text($0.title).tag($0.tab) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        if shownTab == .vars || shownTab == .headers {
            Text(hint).font(fonts.small).foregroundStyle(.secondary)
        }
        switch shownTab {
        case .vars:
            ScrollView { VarsEditor(vars: level.vars, reveal: reveal).card() }
        case .headers:
            ScrollView {
                KvEditor(
                    rows: level.headers, names: HeaderHints.names, valuesFor: HeaderHints.values(for:),
                    lockable: true, reveal: reveal
                )
                .card()
            }
        case .auth:
            AuthEditor(
                auth: level.auth, scope: target == .project ? .project : .folder, projectID: projectID,
                inherited: inheritedAuth,
                manualAuthorization: level.wrappedValue.headers.contains {
                    $0.enabled && $0.lowerName == "authorization"
                }, oauthRel: oauthRel)
        case .http:
            projectHTTP(level)
        }
    }

    private var hint: String {
        switch target {
        case .global: t("scope.hint.global")
        case .project: t("scope.hint.project")
        case .environment: t("scope.hint.environment")
        case .folder: t("scope.hint.folder")
        }
    }

    private var oauthRel: String? {
        if case .folder(let rel, _) = target { return rel + "/_" }
        return nil
    }

    /// Co složka zdědí, včetně neuložených úprav nadřazených úrovní.
    private var inheritedAuth: InheritedAuth? {
        guard case .folder = target, let project = model.projects.active, let chain = parents[target] else {
            return nil
        }
        let edited = Dictionary(
            drafts.compactMap { key, level -> (String, Auth)? in
                if case .folder(let rel, _) = key { return (rel, level.auth) }
                return nil
            }, uniquingKeysWith: { first, _ in first })
        let folders = chain.map { item in
            var item = item
            if let auth = edited[item.rel] { item.config.auth = auth }
            return item
        }
        guard project.id == projectID, let auth = drafts[.project]?.auth else { return nil }
        return InheritedAuth(folders: folders, project: auth)
    }

    private func projectHTTP(_ level: Binding<ScopeLevel>) -> some View {
        Form {
            Section {
                Group {
                LabeledContent(t("project.directory")) {
                    VStack(alignment: .trailing, spacing: Metrics.xs) {
                        Text(model.projects.active?.path ?? "").textSelection(.enabled).lineLimit(2)
                            .truncationMode(.middle)
                        HStack {
                            Button(t("project.revealInFinder")) { revealProject() }
                            Button(t("project.move")) { moveProject() }.disabled(readOnly)
                        }
                    }
                }
                TextField(t("project.name"), text: level.name).textFieldStyle(.roundedBorder)
                TextField(t("scope.description"), text: level.description, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(1...4)
                Toggle(t("scope.ignoreResponses"), isOn: level.ignoreResponsesInGit)
                }
                .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
            }
            Section {
                SettingsRows(settings: level.settings, inherited: model.settings.value.requests.http)
                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
            } footer: {
                Text(t("scope.httpHint")).font(fonts.small).foregroundStyle(.secondary)
            }
        }
        .settingsForm(fill: true)
    }

    private func revealProject() {
        guard let path = model.projects.active?.path else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    /// Výběr nadřazeného adresáře; složka projektu se do něj přesune.
    private func moveProject() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = t("project.move").replacingOccurrences(of: "…", with: "")
        guard panel.runModal() == .OK, let parent = panel.url else { return }
        let id = projectID
        Task { _ = await model.projects.move(id, toParent: parent) }
    }

    // MARK: - Načtení a uložení

    private var changes: [ScopeTarget: ScopeLevel] {
        drafts.mapValues(\.cleaned).filter { originals[$0.key] != $0.value }
    }

    /// Složka potřebuje i projekt (zděděná auth).
    private func load(_ target: ScopeTarget) async {
        error = nil
        do {
            if case .folder = target { try await loadDraft(.project) }
            try await loadDraft(target)
        } catch {
            self.error = errorText(error)
        }
    }

    private func loadDraft(_ target: ScopeTarget) async throws {
        guard drafts[target] == nil else { return }
        let (level, chain) = try await model.environments.loadLevel(projectID, target)
        guard drafts[target] == nil else { return }  // mezitím načteno druhým výběrem
        parents[target] = chain
        originals[target] = level
        drafts[target] = level
    }

    private func save() async {
        saving = true
        defer { saving = false }
        let changes = changes
        if let project = changes[.project], project.name.isEmpty {
            error = t("scope.nameEmpty")
            return
        }
        defer { model.vars.invalidate() }  // i po chybě se část mohla zapsat
        do {
            try await model.environments.saveLevels(projectID, changes: changes, deletedEnvironments: deleted)
            if changes[.project] != nil { await model.projects.reload() }
            dismiss()
        } catch {
            self.error = errorText(error)
        }
    }
}

extension View {
    /// Podbarvená karta jako sekce seskupeného formuláře pro formulářové tabulky.
    func card() -> some View {
        padding(.horizontal, Metrics.lg).padding(.vertical, Metrics.lg)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, Metrics.lg)
    }
}
