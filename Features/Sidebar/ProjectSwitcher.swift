import SwiftUI

/// Přepínač projektů v toolbaru: otevřené projekty, nový, otevřít adresář, zavřít.
struct ProjectSwitcher: View {
    @Environment(\.appFonts) private var fonts
    @Environment(AppModel.self) private var model

    var body: some View {
        let projects = model.projects
        Menu {
            ForEach(projects.list, id: \.id) { par in
                Button {
                    projects.activate(par.id)
                } label: {
                    if par.id == projects.activeID {
                        Label(title(par), systemImage: "checkmark")
                    } else {
                        Text(title(par))
                    }
                }
            }
            if !projects.list.isEmpty { Divider() }
            ForEach(projects.unavailable, id: \.self) { path in
                Menu(URL(fileURLWithPath: path).lastPathComponent + " (\(t("project.notFound")))") {
                    Button(t("project.locate")) { Task { await projects.relocate(path) } }
                    Button(t("project.forget")) { Task { await projects.forget(path) } }
                }
            }
            if !projects.unavailable.isEmpty { Divider() }
            Button(t("project.new")) { model.showNewProject = true }
            Button(t("project.open")) { Task { await projects.openDirectory() } }
            Button(t("menu.importOpenAPI")) { model.startImport() }
            Divider()
            Button(t("project.settings")) { model.openScopeSettings(.project) }
                .disabled(projects.active == nil)
            Button(t("project.close")) {
                Task { await model.closeProject(projects.activeID) }
            }
            .disabled(projects.active == nil)
        } label: {
            Label(projects.active.map(title) ?? t("project.none"), systemImage: "folder")
                .labelStyle(.titleAndIcon)
                .fontWeight(.semibold)
                .padding(.horizontal, 6)
        }
        .help(projects.active?.path ?? "")
    }

    private func title(_ par: ProjectInfo) -> String {
        par.readOnly ? "\(par.name) (\(t("project.readOnly")))" : par.name
    }
}

/// Založení projektu: název a umístění (výchozí `~/Projects/MinorREST`).
struct NewProjectSheet: View {
    @Environment(\.appFonts) private var fonts
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var location = Workspace.defaultProjectsDirectory
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(t("project.newTitle")).font(fonts.heading).padding([.horizontal, .top], 20)
            Form {
                TextField(t("project.name"), text: $name).textFieldStyle(.roundedBorder)
                LabeledContent(t("project.location")) {
                    HStack {
                        Text((location.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                            .help(location.path(percentEncoded: false))
                        Button(t("project.changeLocation"), action: pickLocation)
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(t("common.cancel"), role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(t("common.create"), action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || busy)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 480)
        .onAppear { location = model.settings.value.general.projectsDirectory }
    }

    private func pickLocation() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = location
        if panel.runModal() == .OK, let url = panel.url { location = url }
    }

    private func create() {
        busy = true
        Task {
            if await model.projects.create(name: name, in: location) { dismiss() }
            busy = false
        }
    }
}
