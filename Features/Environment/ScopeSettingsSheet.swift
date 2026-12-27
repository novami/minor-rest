import AppKit
import SwiftUI

/// Cíl nastavení: složka (`rel`) nebo celý projekt.
enum ScopeTarget: Identifiable, Hashable {
    case folder(rel: String, name: String)
    case project

    var id: String {
        switch self {
        case .folder(let rel, _): "f:" + rel
        case .project: "project"
        }
    }
}

/// „Nastavení složky“ / „Nastavení projektu“ (PLAN 8.5): proměnné, hlavičky, auth, u projektu i HTTP
/// nastavení. Úpravy se drží v konceptu a uloží se najednou.
struct ScopeSettingsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appFonts) private var fonts
    let target: ScopeTarget

    private enum Tab: Hashable { case vars, headers, auth, http }

    private struct Draft: Equatable {
        var name = ""
        var description = ""
        var vars: [Var] = []
        var headers: [KeyValue] = []
        var auth = Auth()
        var settings = HTTPSettings()
        var ignoreResponsesInGit = false
    }

    @State private var tab: Tab = {
        switch DebugTools.scopeTab {
        case "headers": .headers
        case "auth": .auth
        case "http": .http
        default: .vars
        }
    }()
    @State private var original: Draft?
    @State private var draft = Draft()
    @State private var readOnly = false
    @State private var inheritedAuth: InheritedAuth?
    @State private var saving = false
    @State private var error: String?

    private var projectID: String { model.projects.activeID }
    private var isProject: Bool { target == .project }
    private var oauthRel: String? {
        if case .folder(let rel, _) = target { return rel + "/_" }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.lg) {
            Text(title).font(fonts.heading)
            Picker("", selection: $tab) {
                Text(t("scope.tab.vars")).tag(Tab.vars)
                Text(t("scope.tab.headers")).tag(Tab.headers)
                Text(t("request.section.auth")).tag(Tab.auth)
                if isProject { Text(t("scope.tab.http")).tag(Tab.http) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if original == nil && error == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if original != nil {
                switch tab {
                case .vars:
                    ScrollView { VarsEditor(vars: $draft.vars, reveal: false).card() }
                case .headers:
                    ScrollView {
                        KvEditor(rows: $draft.headers, names: HeaderHints.names, valuesFor: HeaderHints.values(for:))
                            .card()
                    }
                case .auth:
                    AuthEditor(
                        auth: $draft.auth, scope: isProject ? .project : .folder, projectID: projectID,
                        inherited: inheritedAuth,
                        manualAuthorization: draft.headers.contains {
                            $0.enabled && $0.name.caseInsensitiveCompare("Authorization") == .orderedSame
                        }, oauthRel: oauthRel)
                case .http:
                    projectHTTP
                }
            }

            if let error { Text(error).foregroundStyle(.red).font(fonts.small).textSelection(.enabled) }
            HStack {
                if readOnly { Text(t("project.readOnly")).foregroundStyle(.secondary) }
                Spacer()
                Button(t("common.cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(t("common.save")) { Task { await save() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(original == nil || saving || original == cleaned)
            }
        }
        .sheetFrame(.large)
        .task { await load() }
    }

    private var title: String {
        switch target {
        case .folder(_, let name): t("scope.folderTitle", ["name": name])
        case .project: t("scope.projectTitle", ["name": draft.name])
        }
    }

    private var projectHTTP: some View {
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
                TextField(t("project.name"), text: $draft.name).textFieldStyle(.roundedBorder)
                TextField(t("scope.description"), text: $draft.description, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(1...4)
                Toggle(t("scope.ignoreResponses"), isOn: $draft.ignoreResponsesInGit)
                }
                .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
            }
            Section {
                SettingsRows(settings: $draft.settings, inherited: .builtin)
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

    /// Koncept bez prázdných řádků.
    private var cleaned: Draft {
        var dat = draft
        dat.vars = dat.vars.filter { !$0.name.isEmpty }
        dat.headers = dat.headers.filter { !$0.name.isEmpty }
        dat.name = dat.name.trimmingCharacters(in: .whitespaces)
        return dat
    }

    private func load() async {
        do {
            let project = try await model.projects.project(projectID)
            let (dat, parents): (Draft, [PrepareFolder]) = try await Task.detached {
                switch target {
                case .folder(let rel, _):
                    let cur = try project.loadFolderConfig(rel)
                    return (Draft(vars: cur.vars, headers: cur.headers, auth: cur.auth), try project.folderChain(rel))
                case .project:
                    let cur = project.config
                    return (
                        Draft(
                            name: cur.name, description: cur.description, vars: cur.vars, headers: cur.headers,
                            auth: cur.auth, settings: cur.settings, ignoreResponsesInGit: cur.ignoreResponsesInGit), []
                    )
                }
            }.value
            inheritedAuth = InheritedAuth(folders: parents, project: project.config.auth)
            readOnly = project.readOnly
            draft = dat
            original = dat
        } catch {
            self.error = errorText(error)
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        let dat = cleaned
        if isProject && dat.name.isEmpty {
            error = t("scope.nameEmpty")
            return
        }
        do {
            let project = try await model.projects.project(projectID)
            try await Task.detached {
                switch target {
                case .folder(let rel, _):
                    var cur = try project.loadFolderConfig(rel)
                    cur.vars = dat.vars
                    cur.headers = dat.headers
                    cur.auth = dat.auth
                    try project.saveFolderConfig(rel, cur)
                case .project:
                    var cur = project.config
                    cur.name = dat.name
                    cur.description = dat.description
                    cur.vars = dat.vars
                    cur.headers = dat.headers
                    cur.auth = dat.auth
                    cur.settings = dat.settings
                    cur.ignoreResponsesInGit = dat.ignoreResponsesInGit
                    try project.saveConfig(cur)
                }
            }.value
            if isProject { await model.projects.reload() }
            model.vars.invalidate()
            dismiss()
        } catch {
            self.error = errorText(error)
        }
    }
}

extension View {
    /// Podbarvená karta jako sekce seskupeného formuláře pro formulářové tabulky.
    func card() -> some View {
        padding(.horizontal, Metrics.sm).padding(.vertical, Metrics.lg)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, Metrics.lg)
    }
}
