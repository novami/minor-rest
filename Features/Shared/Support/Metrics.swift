import MinorUI
import SwiftUI

/// Jediná škála odsazení a mezer v aplikaci (body), čísla ve views se nepíšou natvrdo.
enum Metrics {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let sm: CGFloat = 6
    static let md: CGFloat = 8
    static let lg: CGFloat = 12
    static let xl: CGFloat = 16
    static let xxl: CGFloat = 20
    /// Zaoblení štítků, záložek a rámečků.
    static let radius: CGFloat = 6

    /// Velikost sheetu: malý dialog (jen šířka, výšku určí obsah) nebo velký dvoupanelový sheet.
    enum SheetSize {
        case dialog, large

        var width: CGFloat { self == .dialog ? 520 : 760 }
        var height: CGFloat? { self == .dialog ? nil : 560 }
    }
}

/// Čára mezi panely, stejná ve všech aplikacích Minor a výraznější než systémový `Divider`.
struct PanelLine: View {
    var body: some View { Color(nsColor: MinorStyle.divider).frame(height: 1) }
}

extension View {
    /// Čára mezi postranním panelem a obsahem. Na macOS 26 je panel plovoucí a čáru nemá.
    @ViewBuilder
    func sidebarLine() -> some View {
        if #available(macOS 27, *) {
            overlay(alignment: .trailing) {
                Color(nsColor: MinorStyle.divider).frame(width: 1).ignoresSafeArea().allowsHitTesting(false)
            }
        } else {
            self
        }
    }

    /// Nápověda tlačítka s ikonou, pro usnadnění přístupu je to i jeho název (jinak by četlo název obrázku).
    func iconHelp(_ text: String) -> some View { help(text).accessibilityLabel(text) }

    /// Společný rámec sheetu: vnitřní okraj a velikost podle `Metrics.SheetSize`.
    func sheetFrame(_ size: Metrics.SheetSize) -> some View {
        padding(Metrics.xl)
            .frame(width: size.width, height: size.height)
    }

    /// Formulář malého dialogu: seskupený, bez rolování, výšku určí obsah.
    func dialogForm() -> some View {
        formStyle(.grouped).scrollDisabled(true).fixedSize(horizontal: false, vertical: true)
    }
}

/// Text tlačítka s nabídkou v horní liště. Šipka je součástí textu (`menuIndicator(.hidden)`), systémová by stála
/// těsně u zaobleného okraje.
struct ToolbarMenuLabel: View {
    let title: String
    var symbol: String?

    var body: some View {
        HStack(spacing: Metrics.sm) {
            if let symbol { Image(systemName: symbol) }
            Text(title).lineLimit(1)
            Image(systemName: "chevron.down").imageScale(.small).accessibilityHidden(true)
        }
        .padding(.horizontal, Metrics.md)
    }
}
