import SwiftUI

/// Výběr prostředí aktivního projektu v toolbaru: žádné, seznam, správa (PLAN 8.5).
struct EnvironmentPicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let pid = model.projects.activeID
        let envs = model.environments
        let active = envs.active(pid)
        Menu {
            item(t("env.none"), checked: active == nil) { envs.select(pid, nil) }
            if !envs.environments(pid).isEmpty { Divider() }
            ForEach(envs.environments(pid), id: \.id) { elem in
                item(elem.name, checked: elem.id == active?.id) { envs.select(pid, elem.id) }
            }
            Divider()
            Button(t("env.manage")) { model.openEnvironments() }
        } label: {
            ToolbarMenuLabel(title: active.map { t("env.title", ["name": $0.name]) } ?? t("env.none"))
        }
        .menuIndicator(.hidden)
        .disabled(model.projects.active == nil)
        .task(id: model.projects.active?.id) { if let id = model.projects.active?.id { await envs.load(id) } }
    }

    /// Fajfku kreslí systém, obrázek v nabídce macOS 27 skryje.
    private func item(_ title: String, checked: Bool, _ action: @escaping () -> Void) -> some View {
        Toggle(title, isOn: Binding(get: { checked }, set: { _ in action() }))
    }
}
