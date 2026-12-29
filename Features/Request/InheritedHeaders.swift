import SwiftUI

/// Hlavičky z vyšších úrovní, které request pošle, s původem a možností je pro request vypnout
/// (vypnutý řádek stejného názvu v tabulce). Hlavičky přepsané requestem se nezobrazují.
struct InheritedHeaders: View {
    @Environment(\.appFonts) private var fonts
    let request: Request
    let levels: PrepareInput
    let disable: (KeyValue) -> Void

    private var rows: [MergedHeader] {
        var input = levels
        input.request = request
        let own = Set(request.headers.map(\.lowerName))
        return HeaderMerge.inherited(input).filter { !own.contains($0.row.lowerName) }
    }

    var body: some View {
        let rows = rows
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: Metrics.sm) {
                Text(t("headers.inherited")).font(fonts.ui.bold())
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Metrics.lg, verticalSpacing: Metrics.sm) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, hdr in
                        GridRow {
                            Text(hdr.row.name).font(fonts.code)
                            Text(hdr.row.isMasked ? "••••" : hdr.row.value).font(fonts.code).lineLimit(1)
                                .frame(maxWidth: 360, alignment: .leading)
                            Text(VarSourceText.text(hdr.source, hdr.ref)).font(fonts.small)
                                .foregroundStyle(.secondary)
                            Button(t("headers.disable")) { disable(hdr.row) }
                                .buttonStyle(.link).font(fonts.small)
                                .help(t("headers.disableHint"))
                        }
                    }
                }
            }
        }
    }
}
