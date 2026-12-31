#if DEBUG
    import AppKit
    import Carbon.HIToolbox

    /// Nabídky zkoušky klikáním: otevře je myš, vybírají šipky a Enter jako u člověka.
    @MainActor
    final class ClickMenus: NSObject {
        private let hands: ClickHands
        /// Položky naposledy otevřené nabídky, zbývající cesta k výběru a co nabídka poslala.
        private(set) var opened: [String]?
        private var wanted: [String] = []
        private var chosen: String?
        private var steps = 0

        init(_ hands: ClickHands) {
            self.hands = hands
            super.init()
            let center = NotificationCenter.default
            center.addObserver(
                self, selector: #selector(menuOpened(_:)), name: NSMenu.didBeginTrackingNotification, object: nil)
            center.addObserver(
                self, selector: #selector(menuSent(_:)), name: NSMenu.didSendActionNotification, object: nil)
        }

        /// Otevře nabídku na místě a vybere v ní `path` (víc názvů = podnabídka). Bez výběru ji jen přečte a zavře.
        @discardableResult
        func choose(
            _ path: [String], at point: NSPoint, in window: NSWindow, with press: NSEvent.EventType = .leftMouseDown
        ) -> [String] {
            alone {
                (opened, chosen, wanted) = (nil, nil, path)
                hands.post(press, point, in: window)
                if press == .leftMouseDown {
                    let up = Timer(timeInterval: 0.08, repeats: false) { _ in
                        MainActor.assumeIsolated { self.hands.post(.leftMouseUp, point, in: window) }
                    }
                    RunLoop.main.add(up, forMode: .common)
                }
                hands.until(3) { self.opened != nil }
                guard let last = path.last else { return }
                hands.until(3) { self.chosen != nil }
                hands.check("“\(last)” was chosen", chosen == last, "\(chosen ?? "nothing") of \(opened ?? [])")
            }
            hands.wait(0.6)
            return opened ?? []
        }

        /// Příkaz z horní nabídky, kterou má jen aplikace vpředu.
        func command(_ title: String) {
            func find(_ menu: NSMenu) -> (NSMenu, Int)? {
                menu.items.firstIndex { $0.title == title && $0.submenu == nil }.map { (menu, $0) }
                    ?? menu.items.lazy.compactMap { $0.submenu.flatMap(find) }.first
            }
            guard let (menu, index) = NSApp.mainMenu.flatMap(find) else {
                hands.check("the menu has “\(title)”", false)
                return
            }
            menu.update()
            hands.check("“\(title)” applies", menu.items[index].isEnabled)
            menu.performActionForItem(at: index)
            hands.wait(0.5)
        }

        /// Nabídka jedné aplikace zavře nabídky i popovery druhé, scény běží současně, proto vždy jen jedna.
        func alone(_ steps: () -> Void) {
            let lock = open(hands.folder.appending(path: "../menu.lock").path, O_CREAT | O_RDWR, 0o600)
            flock(lock, LOCK_EX)
            steps()
            close(lock)
        }

        @objc private func menuOpened(_ note: Notification) {
            guard let menu = note.object as? NSMenu, menu !== NSApp.mainMenu else { return }
            // Naplní se až po oznámení.
            perform(#selector(answer(_:)), with: menu, afterDelay: 0.3, inModes: [.common, .eventTracking])
        }

        @objc private func menuSent(_ note: Notification) {
            chosen = (note.userInfo?["MenuItem"] as? NSMenuItem)?.title
        }

        @objc private func answer(_ menu: NSMenu) {
            opened = menu.items.map(\.title)
            steps = 0
            walk(menu)
        }

        /// Myš uživatele může ležet nad nabídkou a vybírat také, proto se každý krok dívá, kde je.
        @objc private func walk(_ menu: NSMenu) {
            steps += 1
            guard let title = wanted.first, steps < 60,
                let item = menu.items.first(where: { $0.title == title }), item.isEnabled
            else {
                menu.cancelTracking()
                return
            }
            var next = menu
            if menu.highlightedItem !== item {
                press(kVK_DownArrow, NSDownArrowFunctionKey)
            } else if wanted.count > 1, let submenu = item.submenu {
                press(kVK_RightArrow, NSRightArrowFunctionKey)
                wanted.removeFirst()
                next = submenu
            } else {
                return press(kVK_Return, 13)
            }
            perform(#selector(walk(_:)), with: next, afterDelay: 0.05, inModes: [.common, .eventTracking])
        }

        private func press(_ code: Int, _ scalar: Int) {
            guard let letter = UnicodeScalar(scalar).map(String.init) else { return }
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: scalar > 0xF000 ? [.function, .numericPad] : [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil, characters: letter,
                charactersIgnoringModifiers: letter, isARepeat: false, keyCode: UInt16(code))
            if let event { NSApp.postEvent(event, atStart: false) }
        }
    }
#endif
