import AppKit
import SwiftUI

/// Fonty: UI vždy systémový, kód (URL, hodnoty, těla) na ne-retina Menlo, na retina SF Mono.
struct AppFonts: Equatable, Sendable {
    var isRetina: Bool
    var size: CGFloat = 13

    var ui: Font { uiFont(size) }
    /// Menší text (nápovědy, popisky).
    var small: Font { uiFont(size - 1) }
    /// Nadpis sekce nebo sheetu.
    var heading: Font { ui.bold() }
    /// Větší nadpis (název v náhledu).
    var title: Font { uiFont(size + 2) }
    var smallCode: Font { isRetina ? .system(size: size - 1, design: .monospaced) : .custom("Menlo", size: size - 1) }
    /// Zkratka metody v tabu.
    var badge: Font { .system(size: max(size - 3, 9), weight: .bold, design: .monospaced) }
    var code: Font { isRetina ? .system(size: size, design: .monospaced) : .custom("Menlo", size: size) }

    @MainActor var codeNSFont: NSFont {
        isRetina
            ? .monospacedSystemFont(ofSize: size, weight: .regular)
            : NSFont(name: "Menlo", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    @MainActor var uiNSFont: NSFont { .systemFont(ofSize: size) }

    /// Symbol v ovládacím prvku, velikost nezávislá na nastavení písma.
    static func icon(_ size: CGFloat, weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }

    private func uiFont(_ size: CGFloat) -> Font { .system(size: size) }

    static func forScale(_ scale: CGFloat) -> AppFonts { AppFonts(isRetina: scale >= 2) }
}

extension EnvironmentValues {
    @Entry var appFonts = AppFonts(isRetina: true)
}

/// Hlásí `backingScaleFactor` okna, ve kterém leží (i po přesunu na jiný monitor).
struct BackingScaleReader: NSViewRepresentable {
    @Binding var scale: CGFloat

    func makeNSView(context: Context) -> ScaleView {
        let view = ScaleView()
        view.onChange = { scale = $0 }
        return view
    }

    func updateNSView(_ view: ScaleView, context: Context) {
        view.onChange = { scale = $0 }
    }

    final class ScaleView: NSView {
        var onChange: ((CGFloat) -> Void)?
        private var last: CGFloat = 0

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            report()
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            report()
        }

        private func report() {
            guard let str = window?.backingScaleFactor, str != last else { return }
            last = str
            DispatchQueue.main.async { [weak self] in self?.onChange?(str) }
        }
    }
}
