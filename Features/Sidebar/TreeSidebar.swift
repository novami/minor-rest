import SwiftUI

/// Pole hledání nad stromem projektu. Esc vymaže filtr (prázdné pole vrátí fokus do stromu), ↓/Enter přejde do stromu.
struct TreeSidebar: View {
    @Environment(AppModel.self) private var model
    let font: NSFont

    var body: some View {
        @Bindable var tree = model.tree
        VStack(spacing: 0) {
            HStack(spacing: Metrics.xs) {
                TextField(t("tree.search"), text: $tree.query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { tree.focusTree() }
                    .onKeyPress(.downArrow) {
                        tree.focusTree()
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        if tree.query.isEmpty { tree.focusTree() } else { tree.query = "" }
                        return .handled
                    }
                Button {
                    Task { await tree.createRequest(near: nil) }
                } label: {
                    Image(systemName: "plus").font(AppFonts.icon(15, weight: .bold)).frame(width: 18, height: 18)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .help(t("tree.newRequest"))
                .accessibilityLabel(t("tree.newRequest"))
            }
            .padding(.horizontal, Metrics.md)
            .padding(.vertical, Metrics.sm)
            TreeOutlineView(
                store: tree, version: tree.version, query: tree.query, pendingEdit: tree.pendingEdit,
                focusRequest: tree.focusRequest, font: font
            )
            .overlay {
                if tree.filtering, tree.visibleRoot?.children.isEmpty ?? true {
                    Text(t("tree.noMatches")).foregroundStyle(.secondary)
                }
            }
        }
    }
}
