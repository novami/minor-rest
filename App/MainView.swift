import SwiftUI

/// Rozvržení hlavního okna: sidebar | request / odpověď. Šířku sidebaru a rámec okna ukládá AppKit
/// (autosave `NSSplitView`/`NSWindow`), výšku odpovědi workspace.
struct MainView: View {
    @Environment(AppModel.self) private var model
    @State private var scale: CGFloat = 2
    @State private var sidebarTab = DebugTools.initialSidebarTab

    var body: some View {
        @Bindable var model = model
        let fonts = AppFonts.forScale(scale)
        let responseHeight = Binding(
            get: { CGFloat(model.workspace.ws.responseHeight) },
            set: { hdr in model.workspace.update { $0.responseHeight = Int(hdr) } })
        NavigationSplitView(columnVisibility: $model.columnVisibility) {
            sidebar
                .sidebarLine()
                .navigationSplitViewColumnWidth(min: 180, ideal: 260, max: 600)
        } detail: {
            VStack(spacing: 0) {
                if model.updater.showsReminder, let waiting = model.updater.waiting {
                    UpdateBanner(updater: model.updater, waiting: waiting)
                }
                requestAndResponse(fonts, height: responseHeight)
            }
            .toolbar {
                if !model.updater.showsReminder, let waiting = model.updater.waiting {
                    ToolbarItem(placement: .primaryAction) { UpdateButton(updater: model.updater, waiting: waiting) }
                    ToolbarSpacer(.fixed, placement: .primaryAction)
                }
                ToolbarItem(placement: .primaryAction) { EnvironmentPicker() }
                ToolbarItem(placement: .primaryAction) { VarsOverviewButton() }
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) { ProjectSwitcher() }
        }
        .toolbar(removing: .title)
        .task(id: model.vars.key) { await model.vars.refresh() }
        .sheet(isPresented: $model.showNewProject) { NewProjectSheet() }
        .sheet(
            isPresented: Binding(get: { model.scopeSettings != nil }, set: { if !$0 { model.scopeSettings = nil } })
        ) {
            ScopeSettingsSheet(initial: model.scopeSettings ?? .project)
        }
        .sheet(item: $model.importSession) { ImportSheet(session: $0) }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: Self.isSpecFile) else { return false }
            model.startImport(file: url)
            return true
        }
        .overlay(alignment: .bottom) { ToastStack(center: model.toasts) }
        .background(BackingScaleReader(scale: $scale))
        .background(MainWindowHook(edited: model.tabs.anyDirty) { [tabs = model.tabs] in tabs.mainWindow = $0 })
        .environment(\.appFonts, fonts)
        .font(fonts.ui)
        .frame(minWidth: 900, minHeight: 600)
        .task {
            await model.projects.restore(openProjects: model.settings.value.general.restoreSession)
            #if DEBUG
                DebugTools.runIfRequested(model)
            #endif
        }
    }

    private func requestAndResponse(_ fonts: AppFonts, height: Binding<CGFloat>) -> some View {
        ResponseSplit(height: height, collapsed: activeRun == nil) {
            requestPane
        } bottom: {
            if let tab = model.tabs.active, let run = activeRun {
                ResponsePane(tabID: tab.id, run: run, section: tab.responseSection)
            } else {
                Text(t("response.empty") + " · " + t("response.emptyHint"))
                    .font(fonts.small).foregroundStyle(.secondary).lineLimit(1)
                    .padding(.horizontal, Metrics.md).padding(.vertical, Metrics.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var activeRun: RunStore.Run? { model.tabs.active.flatMap { model.runs.run($0.id) } }

    private static func isSpecFile(_ url: URL) -> Bool {
        url.isFileURL && ["json", "yaml", "yml"].contains(url.pathExtension.lowercased())
    }

    @ViewBuilder private var requestPane: some View {
        VStack(spacing: 0) {
            if model.projects.active != nil { TabBar() }
            if let tab = model.tabs.active {
                RequestEditor(tab: tab).id(tab.projectID + "/" + tab.id)
            } else {
                EmptyState(title: t("request.empty"), hint: t("request.emptyHint"))
            }
        }
    }

    @ViewBuilder private var sidebar: some View {
        if model.projects.active != nil {
            VStack(spacing: 0) {
                Picker("", selection: $sidebarTab) {
                    Text(t("sidebar.project")).tag(0)
                    Text(t("sidebar.history")).tag(1)
                }
                .pickerStyle(.segmented).labelsHidden()
                .padding(.horizontal, Metrics.md).padding(.top, Metrics.sm)
                if sidebarTab == 0 {
                    TreeSidebar(font: AppFonts.forScale(scale).uiNSFont)
                } else {
                    HistoryView()
                }
            }
            .task(id: model.projects.activeID) { await model.tree.load(model.projects.activeID) }
        } else if model.projects.restored {
            VStack(spacing: Metrics.md) {
                EmptyState(title: t("sidebar.noProject"))
                ForEach(model.projects.unavailable, id: \.self) { path in
                    VStack(spacing: Metrics.xs) {
                        Text(t("project.missing", ["path": path]))
                            .font(AppFonts.forScale(scale).small).foregroundStyle(.secondary)
                        HStack {
                            Button(t("project.locate")) { Task { await model.projects.relocate(path) } }
                            Button(t("project.forget")) { Task { await model.projects.forget(path) } }
                        }
                    }
                    .multilineTextAlignment(.center)
                }
            }
            .padding(Metrics.md)
        } else {
            Color.clear
        }
    }
}
