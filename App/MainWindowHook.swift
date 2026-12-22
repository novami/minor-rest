import AppKit
import SwiftUI

/// Napojí hlavní `NSWindow`: tlačítko zavření ukončí aplikaci přes `applicationShouldTerminate` (dotaz na
/// neuložené taby), `isDocumentEdited` = tečka v zavíracím tlačítku. Delegáta okna vlastní SwiftUI, proto
/// se přesměruje jen akce tlačítka.
struct MainWindowHook: NSViewRepresentable {
    let edited: Bool
    let attach: (NSWindow) -> Void

    func makeNSView(context: Context) -> HookView {
        let val = HookView()
        val.attach = attach
        return val
    }

    func updateNSView(_ val: HookView, context: Context) {
        val.edited = edited
        val.window?.isDocumentEdited = edited
    }

    final class HookView: NSView {
        var attach: ((NSWindow) -> Void)?
        var edited = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let wrd = window else { return }
            if let close = wrd.standardWindowButton(.closeButton) {
                close.target = self
                close.action = #selector(closeClicked)
            }
            wrd.isDocumentEdited = edited
            attach?(wrd)
            guard !restored else { return }
            restored = true
            WindowState.restore(wrd)
            WindowState.observe(wrd)
        }

        private var restored = false

        @objc private func closeClicked(_ sender: Any?) {
            NSApp.terminate(sender)
        }
    }
}

/// Pamatuje si, jestli bylo hlavní okno maximalizované (SwiftUI po restartu po aktualizaci obnoví jen rámec).
@MainActor
enum WindowState {
    private static let key = "mainWindowZoomed"

    static func restore(_ wrd: NSWindow) {
        guard UserDefaults.standard.bool(forKey: key) else { return }
        DispatchQueue.main.async { if !wrd.isZoomed { wrd.zoom(nil) } }
    }

    static func observe(_ wrd: NSWindow) {
        for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: wrd, queue: .main) { [weak wrd] _ in
                MainActor.assumeIsolated {
                    if let wrd { UserDefaults.standard.set(wrd.isZoomed, forKey: key) }
                }
            }
        }
    }
}
