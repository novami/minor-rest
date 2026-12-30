import AppKit
import MinorUpdater
import SwiftUI

/// Nabídka novější verze v horní liště: informace, restart a novinky.
struct UpdateButton: View {
    let updater: Updater
    let waiting: WaitingUpdate

    private var name: String { "MinorREST \(waiting.version.description)" }

    var body: some View {
        Menu {
            if waiting.installsOnQuit {
                Text(t("updates.installsOnQuit"))
                Divider()
            }
            Button(t("updates.restartAndUpdate")) { Task { await updater.restartAndUpdate() } }
            if let page = waiting.page {
                Button(t("updates.whatsNew")) { NSWorkspace.shared.open(page) }
            }
        } label: {
            ToolbarMenuLabel(title: name, symbol: "arrow.down.circle")
        }
        .menuIndicator(.hidden)
        .tint(waiting.isOverdue ? .orange : .accentColor)
        .help(t("updates.offer", ["version": waiting.version.description]))
    }
}

/// Pruh nad editorem, když se aktualizace týden odkládá. Skrytí platí do dalšího dne.
struct UpdateBanner: View {
    let updater: Updater
    let waiting: WaitingUpdate

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Metrics.md) {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(.orange).accessibilityHidden(true)
                Text(t("updates.reminder", ["version": waiting.version.description, "days": String(waiting.days)]))
                    .lineLimit(2)
                Spacer()
                Button(t("updates.remindTomorrow")) { updater.closeReminder() }
                if let page = waiting.page {
                    Button(t("updates.whatsNew")) { NSWorkspace.shared.open(page) }
                }
                Button(t("updates.restartAndUpdate")) { Task { await updater.restartAndUpdate() } }
            }
            .controlSize(.small)
            .padding(.horizontal, Metrics.md).padding(.vertical, Metrics.sm)
            PanelLine()
        }
        .accessibilityElement(children: .contain)
    }
}
