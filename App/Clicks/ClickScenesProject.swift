#if DEBUG
    import AppKit
    import Carbon.HIToolbox

    /// Strom projektu a záložky requestů.
    extension ClickCheck {
        func tree() {
            open("Login")
            open("Alfa", in: "Users")
            check(
                "the double click opened the folder",
                rows == ["Users", "Zeta", "Alfa", "Mid", "Orders", "Login", "Secure", "Away"], rows)
            let tabs = model.tabs.list.count
            click(inTree: "Mid", .command)
            check("⌘ click adds to the selection", model.tree.multiSelection.count == 2, model.tree.multiSelection)
            check("⌘ click opens nothing", model.tabs.list.count == tabs && model.tabs.active?.draft.name == "Alfa")
            click(inTree: "Login", .command)
            check(
                "a request of another folder stays out", model.tree.multiSelection.count == 2,
                model.tree.multiSelection)
            click(inTree: "Zeta", .shift)
            check("⇧ click takes the rows between", model.tree.multiSelection.count >= 2, model.tree.multiSelection)
            hands.picture("selection")
            moving()
            changing()
            deleting()
            filtering()
        }

        private func sorted(_ folder: String) -> [String] {
            model.tree.root?.children.first { $0.name == folder }?.children.map(\.name) ?? []
        }

        private func moving() {
            choose("Sort", "By name", inTree: "Users")
            check("sorted by name", hands.until(2) { sorted("Users") == ["Alfa", "Mid", "Zeta"] }, sorted("Users"))
            choose("Sort", "By type (method)", inTree: "Users")
            check("sorted by method", hands.until(2) { sorted("Users") == ["Mid", "Zeta", "Alfa"] }, sorted("Users"))
            // Přetažení řídí systém a umělé události ho nespustí, místo něj se stromu předá, co by dostal od systému.
            click(inTree: "Mid")
            click(inTree: "Zeta", .command)
            check("two are dropped on a folder", drop(["Mid", "Zeta"], on: "Orders"))
            check(
                "both moved",
                hands.until(2) { sorted("Orders") == ["List", "Mid", "Zeta"] && sorted("Users") == ["Alfa"] },
                sorted("Orders"))
            check("they stay selected", model.tree.multiSelection.count == 2, model.tree.multiSelection)
            check("the files moved", !file("orders/mid.req.yaml").isEmpty && file("users/mid.req.yaml").isEmpty)
            check("a folder is not dropped into itself", !drop(["Orders"], on: "Orders"))
            check("a request goes behind a request", drop(["Alfa"], on: "List"))
            check(
                "it is behind it", hands.until(2) { sorted("Orders") == ["List", "Alfa", "Mid", "Zeta"] },
                sorted("Orders"))
            check(
                "the tab follows its file",
                model.tabs.list.first { $0.draft.name == "Alfa" }?.rel.hasPrefix("orders/") == true)
        }

        private func drop(_ names: [String], on target: String) -> Bool {
            guard let outline, let source = outline.dataSource else { return false }
            let items = (0..<outline.numberOfRows).compactMap { outline.item(atRow: $0) as? TreeItem }
            let dragged = items.filter { names.contains($0.node.name) }
            let board = NSPasteboard(name: .init("clicks.\(ULID.make())"))
            board.clearContents()
            board.writeObjects(dragged.compactMap { source.outlineView?(outline, pasteboardWriterForItem: $0) })
            defer { board.releaseGlobally() }
            guard dragged.count == names.count, let item = items.first(where: { $0.node.name == target }) else {
                return false
            }
            let info = ClickDrag(board: board, window: outline.window)
            let operation = source.outlineView?(
                outline, validateDrop: info, proposedItem: item, proposedChildIndex: NSOutlineViewDropOnItemIndex)
            guard operation == .move else { return false }
            return source.outlineView?(outline, acceptDrop: info, item: item, childIndex: -1) ?? false
        }

        private func changing() {
            click(inTree: "Login")
            hands.key(kVK_F2)
            hands.write("Sign in")
            hands.key(kVK_Return)
            check("F2 renames", hands.until(2) { rows.contains("Sign in") }, rows)
            check("the file is renamed", !file("sign-in.req.yaml").isEmpty)
            check("the tab has the new name", model.tabs.projectTabs.contains { model.tabs.name($0) == "Sign in" })
            choose("Rename", inTree: "Sign in")
            hands.write("Nothing")
            hands.key(kVK_Escape)
            check("Escape keeps the name", rows.contains("Sign in") && !rows.contains("Nothing"), rows)
            choose("Duplicate", inTree: "Sign in")
            check("a copy is there", hands.until(2) { rows.contains("Sign in copy") }, rows)
            choose("New Request", inTree: "Users")
            hands.wait(0.5)
            hands.write("Fresh")
            hands.key(kVK_Return)
            check("a new request takes its name", hands.until(2) { sorted("Users") == ["Fresh"] }, sorted("Users"))
            check("it is open", model.tabs.active.map { model.tabs.name($0) } == "Fresh")
            click(inTree: "Users")
            hands.key("n", [.command, .shift])
            hands.write("Inner")
            hands.key(kVK_Return)
            check(
                "⇧⌘N makes a folder in the selected one", hands.until(2) { sorted("Users").contains("Inner") },
                sorted("Users"))
            choose("Folder settings…", inTree: "Users")
            check("the settings of the folder open", hands.until(2) { model.scopeSettings != nil } && sees("Folders"))
            click("Cancel")
            check("Cancel closes them", hands.until(2) { model.scopeSettings == nil })
        }

        private func deleting() {
            click(inTree: "Sign in copy")
            let asked = hands.answering("Cancel") { hands.key(kVK_Delete, .command) }
            check("⌘⌫ asks with the name", asked?.contains("Sign in copy") == true, asked ?? "no dialog")
            check("Cancel keeps it", rows.contains("Sign in copy"))
            hands.answering("Delete") { choose("Delete", inTree: "Sign in copy") }
            check("Delete removes it", hands.until(2) { !rows.contains("Sign in copy") }, rows)
            click(inTree: "Mid")
            click(inTree: "Zeta", .command)
            let many = hands.answering("Delete") { choose("Delete selected (2)", inTree: "Zeta") }
            check("one question for both", many?.contains("2") == true, many ?? "no dialog")
            check("both are gone", hands.until(2) { sorted("Orders") == ["List", "Alfa"] }, sorted("Orders"))
        }

        private func filtering() {
            type("ali", in: fields().joined().first { $0.placeholderString == "Filter…" })
            check("the filter shows nothing", sees("No matches"), rows)
            hands.key(kVK_Escape)
            type("lis", in: fields().joined().first { $0.placeholderString == "Filter…" })
            check("the filter shows the match and its folder", hands.until(2) { rows == ["Orders", "List"] }, rows)
            hands.key(kVK_Escape)
            check("Escape shows all", hands.until(2) { rows.contains("Users") }, rows)
        }

        // MARK: Záložky

        func tabs() {
            open("Login")
            open("Away")
            check("two tabs", model.tabs.projectTabs.count == 2)
            click("Login", .staticText)
            check("a click on a tab shows it", hands.until(1) { model.tabs.active?.draft.name == "Login" })
            section("Docs")
            hands.wait(0.3)
            check("the docs are shown", model.tabs.active?.section == .docs)
            section("Params")
            type(
                "http://127.0.0.1:\(ports[0])/echo?a=1",
                in: fields().joined().first { $0.stringValue.contains("base") })
            check(
                "the address splits its parameters", model.tabs.active?.draft.params.query.map(\.name) == ["a"],
                model.tabs.active?.draft.params.query ?? [])
            check("the tab is unsaved", model.tabs.active?.dirty == true)
            let kept = hands.answering("Cancel") { hands.key("w", .command) }
            check("⌘W asks", kept?.contains("Login") == true, kept ?? "no dialog")
            check("Cancel keeps the tab", model.tabs.projectTabs.count == 2)
            hands.key("s", .command)
            check(
                "⌘S saves",
                hands.until(2) { model.tabs.active?.dirty == false } && file("login.req.yaml").contains("/echo"),
                file("login.req.yaml"))
            hands.key("l", .command)
            hands.key(kVK_Return)
            check("⌘L and Return send", received()?.path == "/echo?a=1", state)
            curl()
            responses()
            closing()
        }

        private func curl() {
            let command = "curl -X PUT 'http://127.0.0.1:\(ports[0])/echo' -H 'X-Pasted: yes' -d 'body'"
            hands.key("l", .command)
            hands.key("a", .command)
            (hands.front?.firstResponder as? NSTextView)?.insertText(
                command, replacementRange: NSRange(location: NSNotFound, length: 0))
            check("a pasted cURL is offered", sees("Import cURL"))
            click("Import cURL")
            let draft = model.tabs.active?.draft
            check(
                "it is imported", draft?.method == "PUT" && draft?.headers.contains { $0.name == "X-Pasted" } == true,
                draft.map { "\($0)" } ?? "")
            check("it is sent", send()?.headers["x-pasted"] == "yes", state)
        }

        private func responses() {
            for name in ["Headers", "Cookies", "Timing"] { click(name, .button, all(name, .button).count - 1) }
            check("the response shows its timing", model.tabs.active?.responseSection == .timing)
            hands.key("s", [.command, .shift])
            click("Versions")
            check(
                "the version is saved",
                hands.until(2) { !model.runs.versions.isEmpty } && model.tabs.active?.responseSection == .versions)
            hands.wait(0.5)
            hands.picture("versions")
            click("History", .radioButton)
            hands.wait(0.5)
            check("the history has the sends", model.runs.historyItems.count == 2, model.runs.historyItems.count)
            hands.picture("history")
            click("Project", .radioButton)
        }

        private func closing() {
            let saved = hands.answering("Save") { hands.key("w", .command) }
            check("closing asks and saves", saved != nil && hands.until(2) { model.tabs.projectTabs.count == 1 })
            check("the change is in the file", file("login.req.yaml").contains("PUT"), file("login.req.yaml"))
            click("Settings", .button, 0)
            hands.key(",", .command)
            check("the settings open", hands.until(2) { hands.front?.title == "General" }, hands.front?.title ?? "")
            choose("Čeština", in: all("Automatic (system)", .popUpButton).first)
            check(
                "the language changes at once",
                hands.until(2) {
                    hands.front.map { ClickElement.all(in: $0) }?.contains { $0.isCalled("Jazyk") } == true
                })
            check(
                "the window and its tabs too", hands.until(1) { hands.front?.title == "Obecné" },
                hands.front?.title ?? "")
            hands.picture("settings")
            hands.key("w", .command)
            check(
                "⌘W closes only the settings",
                hands.until(2) { hands.front?.title != "Obecné" } && model.tabs.projectTabs.count == 1)
            check("the main window is Czech too", sees("Odeslat"))
        }
    }

    /// Co by strom při přetažení dostal od systému.
    private final class ClickDrag: NSObject, NSDraggingInfo {
        let draggingPasteboard: NSPasteboard
        let draggingDestinationWindow: NSWindow?
        let draggingSourceOperationMask: NSDragOperation = .move
        let draggingLocation = NSPoint.zero
        let draggedImageLocation = NSPoint.zero
        let draggedImage: NSImage? = nil
        let draggingSource: Any? = nil
        let draggingSequenceNumber = 1
        var draggingFormation = NSDraggingFormation.none
        var animatesToDestination = false
        var numberOfValidItemsForDrop = 1
        let springLoadingHighlight = NSSpringLoadingHighlight.none

        init(board: NSPasteboard, window: NSWindow?) {
            draggingPasteboard = board
            draggingDestinationWindow = window
        }

        func slideDraggedImage(to screenPoint: NSPoint) {}
        func resetSpringLoading() {}
        func enumerateDraggingItems(
            options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
            searchOptions: [NSPasteboard.ReadingOptionKey: Any],
            using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
        ) {}
    }
#endif
