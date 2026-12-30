import SwiftUI

/// Panel odpovědi aktivního tabu (PLAN 8.4): odesílání, chyba, nebo meta bar + záložky.
struct ResponsePane: View {
    let tabID: String
    let run: RunStore.Run
    let section: ResponseSection
    @Environment(AppModel.self) private var model
    @Environment(\.appFonts) private var fonts

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if run.running {
                sending
            } else if let res = run.result, res.error == nil {
                ResponseMetaBar(result: res).padding(.horizontal, Metrics.md).padding(.vertical, Metrics.sm)
                warnings
                PanelLine()
                ResponseTabs(tabID: tabID, run: run, result: res, section: section)
            } else if let error = run.error {
                ErrorPanel(error: error)
                warnings
                Spacer(minLength: 0)
            }
        }
    }

    private var sending: some View {
        VStack(spacing: Metrics.md) {
            HStack(spacing: Metrics.md) {
                ProgressView().controlSize(.small)
                TimelineView(.periodic(from: run.started, by: 0.1)) { ctx in
                    Text(
                        t("response.sending") + " "
                            + fmtMs(ctx.date.timeIntervalSince(run.started) * 1000)
                    )
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                }
            }
            Button(t("request.cancel")) { model.cancelRun() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var warnings: some View {
        let items = warningTexts
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: Metrics.xxs) {
                ForEach(items, id: \.self) { str in
                    Label(str, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
            .font(fonts.small)
            .padding(.horizontal, Metrics.md).padding(.bottom, Metrics.sm)
        }
    }

    private var warningTexts: [String] {
        var out: [String] = []
        if !run.unresolved.isEmpty {
            out.append(t("response.unresolved", ["names": run.unresolved.joined(separator: ", ")]))
        }
        return out
    }
}

/// Červený panel chyby sítě/přípravy: lokalizovaná zpráva + technický detail.
struct ErrorPanel: View {
    let error: ErrorParts
    @Environment(\.appFonts) private var fonts

    var body: some View {
        HStack(alignment: .top, spacing: Metrics.md) {
            Image(systemName: "xmark.octagon.fill").foregroundStyle(.red).font(AppFonts.icon(22))
            VStack(alignment: .leading, spacing: Metrics.xs) {
                Text(error.message).bold()
                if !error.detail.isEmpty {
                    Text(error.detail).font(fonts.small).foregroundStyle(.secondary)
                }
            }
            .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(Metrics.lg)
        .background(Color.red.opacity(0.1), in: .rect(cornerRadius: Metrics.radius))
        .overlay(RoundedRectangle(cornerRadius: Metrics.radius).stroke(Color.red.opacity(0.4)))
        .padding(Metrics.md)
    }
}

/// Čísla dle jazyka UI (PLAN 8.1).
@MainActor func fmtBytes(_ num: Int64) -> String {
    DisplayFormat.bytes(num, locale: Locale(identifier: L10n.shared.code))
}

@MainActor func fmtMs(_ ms: Double) -> String {
    DisplayFormat.duration(ms: ms, locale: Locale(identifier: L10n.shared.code))
}
