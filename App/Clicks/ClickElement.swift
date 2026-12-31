#if DEBUG
    import AppKit

    /// Prvek okna tak, jak ho aplikace popisuje usnadnění přístupu. Uzly SwiftUI se k `NSAccessibilityProtocol`
    /// nehlásí, i když jeho metody mají, proto se volají podle jména.
    @MainActor
    struct ClickElement {
        let object: NSObject
        let window: NSWindow
        /// Rolovací oblast, ve které prvek leží.
        var scroll: NSScrollView?

        var role: String { text("accessibilityRole") }
        var label: String { text("accessibilityLabel") }
        var title: String { text("accessibilityTitle") }
        var help: String { text("accessibilityHelp") }
        var placeholder: String { text("accessibilityPlaceholderValue") }
        var value: String { ask("accessibilityValue").map { "\($0)" } ?? "" }
        var enabled: Bool {
            typealias Get = @convention(c) (NSObject, Selector) -> Bool
            return call("isAccessibilityEnabled", as: Get.self).map { $0.0(object, $0.1) } ?? true
        }
        /// Rámec v souřadnicích okna.
        var frame: NSRect {
            typealias Get = @convention(c) (NSObject, Selector) -> NSRect
            guard let (get, name) = call("accessibilityFrame", as: Get.self) else { return .zero }
            return window.convertFromScreen(get(object, name))
        }
        var center: NSPoint { NSPoint(x: frame.midX, y: frame.midY) }
        var name: String { [label, title, value, help, placeholder].first { !$0.isEmpty } ?? role }

        /// Za názvem záložky může být počet („Headers, 2“).
        func isCalled(_ name: String) -> Bool {
            [label, title, value, help, placeholder].contains(name) || label.hasPrefix(name + ", ")
        }

        var children: [ClickElement] {
            (ask("accessibilityChildren") as? [NSObject] ?? []).map { ClickElement(object: $0, window: window) }
        }

        /// Všechny prvky okna. Pohled ze SwiftUI vnořený do AppKitu o sobě rodiči neřekne, proto se projdou i pohledy.
        static func all(in window: NSWindow) -> [ClickElement] {
            var seen: Set<ObjectIdentifier> = []
            var out: [ClickElement] = []
            func walk(_ element: ClickElement, _ depth: Int) {
                var element = element
                if let scroll = element.object as? NSScrollView { element.scroll = scroll }
                guard depth < 80, seen.insert(ObjectIdentifier(element.object)).inserted else { return }
                out.append(element)
                for var child in element.children {
                    child.scroll = element.scroll
                    walk(child, depth + 1)
                }
                guard let view = element.object as? NSView else { return }
                for child in view.subviews where !child.isHidden {
                    walk(ClickElement(object: child, window: window, scroll: element.scroll), depth + 1)
                }
            }
            if let frame = window.contentView?.superview { walk(ClickElement(object: frame, window: window), 0) }
            return out
        }

        /// Odroluje k prvku, který z některé rolovací oblasti není vidět.
        func reveal() -> Bool {
            var moved = false
            var next = scroll
            while let area = next, let content = area.documentView {
                let place = content.convert(frame, from: nil).insetBy(dx: 0, dy: -8)
                if !content.visibleRect.contains(place), content.scrollToVisible(place) { moved = true }
                next = area.enclosingScrollView
            }
            return moved
        }

        private func text(_ name: String) -> String { ask(name) as? String ?? "" }

        private func ask(_ name: String) -> Any? {
            let selector = NSSelectorFromString(name)
            guard object.responds(to: selector) else { return nil }
            return object.perform(selector)?.takeUnretainedValue()
        }

        private func call<Function>(_ name: String, as type: Function.Type) -> (Function, Selector)? {
            let selector = NSSelectorFromString(name)
            guard object.responds(to: selector), let method = object.method(for: selector) else { return nil }
            return (unsafeBitCast(method, to: type), selector)
        }
    }
#endif
