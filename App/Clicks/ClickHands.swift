#if DEBUG
    import AppKit
    import Carbon.HIToolbox

    /// Myš a klávesy zkoušky klikáním: události jdou frontou aplikace, takže co by překáželo člověku, překáží i tady.
    @MainActor
    final class ClickHands {
        let folder: URL
        private(set) var failures = 0

        init(folder: URL) { self.folder = folder }

        // MARK: Výsledky

        @discardableResult
        func check(_ name: String, _ ok: Bool, _ found: @autoclosure () -> Any = "") -> Bool {
            if !ok {
                failures += 1
                picture("fail\(failures)")
            }
            print(ok ? "OK  " : "FAIL", name, ok ? "" : "– found: \(found())")
            return ok
        }

        func picture(_ name: String) {
            guard let view = front?.contentView?.superview,
                let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
            else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: folder.appending(path: name + ".png"))
        }

        // MARK: Okna

        /// Okno, které by měl člověk vpředu.
        var front: NSWindow? {
            func takes(_ window: NSWindow) -> Bool {
                window.isVisible && window.canBecomeKey && (window as? NSPanel)?.becomesKeyOnlyIfNeeded != true
            }
            if let modal = NSApp.modalWindow { return modal }
            let shown = NSApp.orderedWindows.first(where: takes)
            let top = shown.map { window in window.childWindows?.last(where: takes) ?? window }
            return top.map { $0.attachedSheet ?? $0 }
        }

        /// Aplikace běží za tou, ve které uživatel pracuje, a klávesy jí brát nesmí. AppKitu se proto tvrdí, že je
        /// vpředu, jinak by nedoručil zkratky a zahodil první kliknutí do okna.
        func takeKeys() {
            func answer(_ type: AnyClass, _ name: Selector, _ block: Any) {
                guard let method = class_getInstanceMethod(type, name) else { return print("FAIL no", name) }
                method_setImplementation(method, imp_implementationWithBlock(block))
            }
            let window: @convention(block) (AnyObject) -> NSWindow? = { _ in self.front }
            let main: @convention(block) (AnyObject) -> NSWindow? = { _ in self.front?.sheetParent ?? self.front }
            let isFront: @convention(block) (NSWindow) -> Bool = { $0 === self.front }
            let isMain: @convention(block) (NSWindow) -> Bool = { $0 === self.front?.sheetParent ?? self.front }
            let yes: @convention(block) (AnyObject) -> Bool = { _ in true }
            let takesFirst: @convention(block) (AnyObject, NSEvent?) -> Bool = { _, _ in true }
            answer(NSApplication.self, #selector(getter: NSApplication.keyWindow), window)
            answer(NSApplication.self, #selector(getter: NSApplication.mainWindow), main)
            answer(NSApplication.self, #selector(getter: NSApplication.isActive), yes)
            answer(NSWindow.self, #selector(getter: NSWindow.isKeyWindow), isFront)
            answer(NSWindow.self, #selector(getter: NSWindow.isMainWindow), isMain)
            // Okna scén leží na sobě a zakryté by SwiftUI nepřekreslovalo.
            let visible: @convention(block) (AnyObject) -> UInt = { _ in NSWindow.OcclusionState.visible.rawValue }
            answer(NSWindow.self, #selector(getter: NSWindow.occlusionState), visible)
            answer(NSView.self, #selector(NSView.acceptsFirstMouse(for:)), takesFirst)
            // SwiftUI popisuje svůj obsah, až když o něj někdo stojí.
            NSApp.perform(
                NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true as NSNumber,
                with: "AXEnhancedUserInterface")
        }

        /// Nechá aplikaci zpracovat události, nejdéle `seconds`, dokud neplatí `done`.
        @discardableResult
        func until(_ seconds: Double, _ done: () -> Bool) -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while !done() {
                if Date() > end { return false }
                let event = NSApp.nextEvent(
                    matching: .any, until: Date().addingTimeInterval(0.02), inMode: .default, dequeue: true)
                guard let event else { continue }
                let plain = event.modifierFlags.isDisjoint(with: [.command, .control, .option, .function])
                if event.type == .keyDown || event.type == .keyUp, plain, let front {
                    front.sendEvent(event)  // systém má o předním okně jinou představu
                } else {
                    NSApp.sendEvent(event)
                }
            }
            return true
        }

        func wait(_ seconds: Double) { until(seconds) { false } }

        // MARK: Myš

        func post(
            _ type: NSEvent.EventType, _ point: NSPoint, in window: NSWindow,
            _ modifiers: NSEvent.ModifierFlags = [], clicks: Int = 1
        ) {
            let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: clicks, pressure: 1)
            if let event { NSApp.postEvent(event, atStart: false) }
        }

        func press(
            at point: NSPoint, in window: NSWindow, _ modifiers: NSEvent.ModifierFlags = [], clicks: Int = 1
        ) {
            // Prst chvíli zůstane dole. Pouští ho časovač, protože některé prvky na něj čekají ve vlastní smyčce.
            for count in 1...clicks {
                post(.leftMouseDown, point, in: window, modifiers, clicks: count)
                let up = Timer(timeInterval: 0.08, repeats: false) { _ in
                    MainActor.assumeIsolated {
                        self.post(.leftMouseUp, point, in: window, modifiers, clicks: count)
                    }
                }
                for mode in [RunLoop.Mode.common, .eventTracking] { RunLoop.main.add(up, forMode: mode) }
                wait(0.12)
            }
            wait(0.35)
        }

        // MARK: Klávesy

        /// Klávesy uživatelova rozložení: písmeno Z je na českém jinde než na americkém.
        private lazy var codes: [String: Int] = (0..<50).reduce(into: [:]) { codes, code in
            if let letter = Self.event(code, [])?.charactersIgnoringModifiers {
                codes[letter] = codes[letter] ?? code
            }
        }

        private static func event(_ code: Int, _ modifiers: NSEvent.ModifierFlags, isDown: Bool = true) -> NSEvent? {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: isDown)
            event?.flags = CGEventFlags(rawValue: UInt64(modifiers.rawValue))
            return event.flatMap(NSEvent.init(cgEvent:))
        }

        /// Zkratka s písmenem.
        func key(_ letter: String, _ modifiers: NSEvent.ModifierFlags) {
            if let code = codes[letter] { key(code, modifiers) } else { check("the layout has “\(letter)”", false) }
        }

        func key(_ code: Int, _ modifiers: NSEvent.ModifierFlags = []) {
            if modifiers.isEmpty {
                return send(code, Self.event(code, [])?.charactersIgnoringModifiers ?? "")
            }
            for isDown in [true, false] {
                Self.event(code, modifiers, isDown: isDown).map { NSApp.postEvent($0, atStart: false) }
            }
            wait(0.4)
        }

        private func send(_ code: Int, _ characters: String) {
            postKey(code, characters)
            wait(0.3)
        }

        private func postKey(_ code: Int, _ characters: String) {
            guard let window = front else { return }
            // Okno, které přijde dopředu, dá svůj text klávesnici, tady mu to nikdo neřekne.
            if let view = window.firstResponder as? NSView, NSTextInputContext.current !== view.inputContext {
                view.inputContext?.activate()
            }
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: characters,
                    charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(code))
                if let event { NSApp.postEvent(event, atStart: false) }
            }
        }

        /// Píše tam, kde je kurzor. Písmena posílá časovač: otevřený našeptávač čeká na další klávesu ve vlastní
        /// smyčce, a zůstane-li otevřený i po posledním písmenu, zavře ho Escape.
        func write(_ text: String) {
            var letters = Array(text)
            var idle = 0
            let timer = Timer(timeInterval: 0.03, repeats: true) { _ in
                MainActor.assumeIsolated {
                    if letters.isEmpty {
                        idle += 1
                        if idle == 20 { self.postKey(kVK_Escape, "\u{1b}") }
                    } else {
                        let letter = letters.removeFirst()
                        self.postKey(letter == " " ? kVK_Space : kVK_ANSI_A, String(letter))
                    }
                }
            }
            for mode in [RunLoop.Mode.common, .eventTracking] { RunLoop.main.add(timer, forMode: mode) }
            until(10) { letters.isEmpty && idle > 5 }
            timer.invalidate()
            wait(0.2)
        }

        // MARK: Dialogy

        /// Provede `steps` a na `NSAlert`, který se při nich ukáže, odpoví tlačítkem `button`. Vrátí text dialogu.
        /// Dialog drží vlastní smyčku, proto odpovídá časovač.
        @discardableResult
        func answering(_ button: String, _ steps: () -> Void) -> String? {
            var text: String?
            let timer = Timer(timeInterval: 0.2, repeats: true) { _ in
                MainActor.assumeIsolated {
                    guard text == nil, let view = NSApp.modalWindow?.contentView else { return }
                    let all = Self.views(NSButton.self, in: view)
                    text = Self.views(NSTextField.self, in: view).map(\.stringValue).joined(separator: " ")
                    self.picture("alert-\(button)")
                    guard let found = all.first(where: { $0.title == button }) else {
                        self.check("the dialog has “\(button)”", false, all.map(\.title))
                        return NSApp.stopModal(withCode: .cancel)
                    }
                    found.performClick(nil)  // tlačítka dialogu berou myš gesty, umělé události je nespustí
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            steps()
            until(2) { text != nil }
            timer.invalidate()
            wait(0.4)
            return text
        }

        static func views<View: NSView>(_ type: View.Type, in view: NSView) -> [View] {
            ((view as? View).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
        }
    }
#endif
