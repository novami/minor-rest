import SwiftUI

/// Okno Prostředí (⌘E): záložky Prostředí | Proměnné projektu | Globální (PLAN 8.5). Úpravy se drží
/// v konceptu a uloží se najednou; tajné hodnoty se čtou z Keychain při otevření.
struct EnvironmentsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appFonts) private var fonts

    private struct Draft: Identifiable {
        let id = UUID()
        var env: EnvironmentConfig
    }

    private enum Tab: Hashable { case envs, project, globals }

    @State private var tab = Tab.envs
    @State private var original: EnvironmentsStore.Editable?
    @State private var drafts: [Draft] = []
    @State private var projectVars: [Var] = []
    @State private var globals: [Var] = []
    @State private var selection: UUID?
    @State private var reveal = false
    @State private var saving = false
    @State private var error: String?

    private var projectID: String { model.projects.activeID }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.lg) {
            Picker("", selection: $tab) {
                Text(t("envs.tab.envs")).tag(Tab.envs)
                Text(t("envs.tab.project")).tag(Tab.project)
                Text(t("envs.tab.globals")).tag(Tab.globals)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if original == nil {
                ProgressView().opacity(error == nil ? 1 : 0).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                switch tab {
                case .envs: environments
                case .project: single(t("envs.projectHint"), $projectVars)
                case .globals: single(t("envs.globalsHint"), $globals)
                }
            }

            if let error { Text(error).foregroundStyle(.red).font(fonts.small).textSelection(.enabled) }
            HStack {
                Toggle(t("envs.reveal"), isOn: $reveal).toggleStyle(.checkbox)
                if original?.readOnly == true { Text(t("project.readOnly")).foregroundStyle(.secondary) }
                Spacer()
                Button(t("common.cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(t("common.save")) { Task { await save() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(original == nil || saving || !isDirty)
            }
        }
        .sheetFrame(.large)
        .task { await load() }
    }

    // MARK: - Záložka Prostředí

    private var environments: some View {
        HStack(alignment: .top, spacing: Metrics.lg) {
            VStack(spacing: Metrics.sm) {
                List(selection: $selection) {
                    ForEach(drafts) { dat in Text(dat.env.name.isEmpty ? t("envs.newName") : dat.env.name).tag(dat.id) }
                }
                .listStyle(.bordered)
                HStack {
                    Button {
                        add()
                    } label: {
                        Image(systemName: "plus")
                    }.help(t("envs.add"))
                    Button {
                        duplicate()
                    } label: {
                        Image(systemName: "plus.square.on.square")
                    }
                    .help(t("envs.duplicate")).disabled(selectedIndex == nil)
                    Button {
                        remove()
                    } label: {
                        Image(systemName: "minus")
                    }
                    .help(t("envs.delete")).disabled(selectedIndex == nil)
                    Spacer()
                }
                .buttonStyle(.borderless)
            }
            .frame(width: 190)
            if let i = selectedIndex {
                VStack(alignment: .leading, spacing: Metrics.md) {
                    TextField(t("envs.name"), text: $drafts[i].env.name).textFieldStyle(.roundedBorder)
                    ScrollView { VarsEditor(vars: $drafts[i].env.vars, reveal: reveal) }
                }
            } else {
                Text(t("envs.empty")).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func single(_ hint: String, _ vars: Binding<[Var]>) -> some View {
        VStack(alignment: .leading, spacing: Metrics.md) {
            Text(hint).font(fonts.small).foregroundStyle(.secondary)
            ScrollView { VarsEditor(vars: vars, reveal: reveal) }
        }
    }

    // MARK: - Akce

    private var selectedIndex: Int? { drafts.firstIndex { $0.id == selection } }

    /// ID se přidělí hned, aby opakované uložení po chybě nezaložilo prostředí podruhé.
    private func add() {
        var env = EnvironmentConfig(name: t("envs.newName"))
        env.id = ULID.make()
        drafts.append(Draft(env: env))
        selection = drafts.last?.id
    }

    private func duplicate() {
        guard let i = selectedIndex else { return }
        var elem = drafts[i].env
        elem.id = ULID.make()
        elem.name = t("envs.copyName", ["name": elem.name])
        drafts.insert(Draft(env: elem), at: i + 1)
        selection = drafts[i + 1].id
    }

    private func remove() {
        guard let i = selectedIndex else { return }
        drafts.remove(at: i)
        selection = drafts.isEmpty ? nil : drafts[min(i, drafts.count - 1)].id
    }

    private var edited: EnvironmentsStore.Editable {
        .init(
            environments: drafts.map(\.env), projectVars: projectVars.filter { !$0.name.isEmpty },
            globals: globals.filter { !$0.name.isEmpty }, readOnly: original?.readOnly ?? false)
    }

    private var isDirty: Bool {
        guard let opt = original else { return false }
        let elem = edited
        return elem.environments != opt.environments || elem.projectVars != opt.projectVars
            || elem.globals != opt.globals
    }

    private func load() async {
        do {
            let data = try await model.environments.loadEditable(projectID)
            original = data
            drafts = data.environments.map { Draft(env: $0) }
            projectVars = data.projectVars
            globals = data.globals
            selection =
                model.environments.active(projectID).flatMap { arg in drafts.first { $0.env.id == arg.id }?.id }
                ?? drafts.first?.id
        } catch {
            self.error = errorText(error)
        }
    }

    private func save() async {
        guard let original else { return }
        saving = true
        defer { saving = false }
        var edited = edited
        edited.environments = edited.environments.map { elem in
            var elem = elem
            elem.vars = elem.vars.filter { !$0.name.isEmpty }
            return elem
        }
        defer { model.vars.invalidate() }  // proměnné projektu se mohly změnit
        do {
            try await model.environments.saveEditable(projectID, original: original, edited: edited)
            dismiss()
        } catch {
            self.error = errorText(error)
        }
    }
}

/// Tabulka proměnných `zapnuto / název / hodnota / 🔒 / smazat`; psaní do posledního řádku přidá nový.
/// Tajná hodnota se zobrazuje jako `••••`, dokud není zapnuto „Zobrazit hodnoty“.
struct VarsEditor: View {
    @Environment(\.appFonts) private var fonts
    @Binding var vars: [Var]
    var reveal: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.xs) {
            HStack(spacing: Metrics.sm) {
                Color.clear.frame(width: 16, height: 1)
                Text(t("kv.name")).padding(.leading, Metrics.sm).frame(maxWidth: .infinity, alignment: .leading)
                Text(t("kv.value")).padding(.leading, Metrics.sm).frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: 20, height: 1)
                Color.clear.frame(width: 16, height: 1)
            }
            .font(fonts.small).foregroundStyle(.secondary)
            ForEach(0...vars.count, id: \.self) { row($0) }
        }
    }

    @ViewBuilder private func row(_ i: Int) -> some View {
        let ghost = i >= vars.count
        let buf = binding(i)
        HStack(spacing: Metrics.sm) {
            Toggle("", isOn: buf.enabled).labelsHidden().toggleStyle(.checkbox)
                .frame(width: 16).opacity(ghost ? 0 : 1).disabled(ghost)
            TextField("", text: buf.name, prompt: ghost ? Text(t("kv.name")) : nil)
                .textFieldStyle(.roundedBorder).font(fonts.code)
            Group {
                if buf.wrappedValue.secret && !reveal {
                    SecureField("", text: buf.value).textFieldStyle(.roundedBorder).font(fonts.code)
                } else {
                    TextField("", text: buf.value, prompt: ghost ? Text(t("kv.value")) : nil)
                        .textFieldStyle(.roundedBorder).font(fonts.code)
                }
            }
            Toggle(isOn: buf.secret) { Image(systemName: buf.wrappedValue.secret ? "lock.fill" : "lock.open") }
                .toggleStyle(.button).buttonStyle(.borderless)
                .frame(width: 20).opacity(ghost ? 0 : 1).disabled(ghost)
                .help(t("envs.secret"))
            Button {
                vars.remove(at: i)
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless).foregroundStyle(.secondary)
            .frame(width: 16).opacity(ghost ? 0 : 1).disabled(ghost)
            .help(t("kv.delete"))
        }
        .opacity(buf.wrappedValue.enabled || ghost ? 1 : 0.55)
    }

    /// Duch řádek se stane skutečným při prvním zápisu (stejný index → pole neztratí fokus).
    private func binding(_ i: Int) -> Binding<Var> {
        Binding(
            get: { i < vars.count ? vars[i] : Var() },
            set: { val in
                if i < vars.count { vars[i] = val } else if val != Var() { vars.append(val) }
            })
    }
}
