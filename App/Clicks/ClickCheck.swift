#if DEBUG
    import AppKit
    import Carbon.HIToolbox

    /// Používá okno jako člověk a po každém kroku vypíše OK nebo FAIL. Projekty a servery připraví `Scripts/clicks.sh`.
    @MainActor
    final class ClickCheck {
        let model: AppModel
        let hands: ClickHands
        let menus: ClickMenus
        /// Porty zkušebních serverů: hlavní, cizí adresa a HTTPS s vlastním certifikátem.
        let ports: [Int]
        let folder: URL

        init(_ model: AppModel, folder: URL, ports: [Int]) {
            self.model = model
            self.folder = folder
            self.ports = ports
            hands = ClickHands(folder: folder)
            menus = ClickMenus(hands)
        }

        /// Z časovače, ne z úlohy: ta by držela hlavní frontu a aplikace by mezi kroky nic nestihla.
        func start(_ scene: String) {
            let timer = Timer(timeInterval: 0.5, repeats: false) { _ in
                MainActor.assumeIsolated { self.run(scene) }
            }
            RunLoop.main.add(timer, forMode: .common)
        }

        private func run(_ scene: String) {
            setvbuf(stdout, nil, _IOLBF, 0)
            guard ports.count == 3 else { return print("FAIL no servers") }
            hands.front?.setContentSize(NSSize(width: 1300, height: 860))
            hands.takeKeys()
            hands.wait(1)
            switch scene {
            case "tree": tree()
            case "auth": auth()
            case "levels": levels()
            case "consent": consent()
            case "tables": tables()
            case "tabs": tabs()
            default: check("scene \(scene)", false)
            }
            let failures = hands.failures
            print("clicks:", scene, failures == 0 ? "all OK" : "\(failures) FAILED")
            exit(failures == 0 ? 0 : 1)  // ukončení by se ptalo na neuložené záložky
        }

        // MARK: Hledání a klikání

        func check(_ name: String, _ ok: Bool, _ found: @autoclosure () -> Any = "") {
            hands.check(name, ok, found())
        }

        /// Prvky předního okna s daným názvem shora dolů.
        func all(_ name: String, _ role: NSAccessibility.Role? = nil) -> [ClickElement] {
            guard let window = hands.front else { return [] }
            return ClickElement.all(in: window)
                .filter { (role == nil || $0.role == role?.rawValue) && $0.isCalled(name) && !$0.frame.isEmpty }
                .sorted { ($1.frame.midY, $0.frame.minX) < ($0.frame.midY, $1.frame.minX) }
        }

        func sees(_ name: String, _ role: NSAccessibility.Role? = nil, within seconds: Double = 3) -> Bool {
            hands.until(seconds) { !all(name, role).isEmpty }
        }

        func find(_ name: String, _ role: NSAccessibility.Role? = nil, _ index: Int = 0) -> ClickElement? {
            _ = hands.until(3) { all(name, role).count > index }
            let found = all(name, role)
            if found.indices.contains(index) { return found[index] }
            hands.check("“\(name)” is there", false, "nothing")
            return nil
        }

        func click(
            _ name: String, _ role: NSAccessibility.Role? = .button, _ index: Int = 0,
            _ modifiers: NSEvent.ModifierFlags = [], clicks: Int = 1
        ) {
            guard let element = find(name, role, index), reachable(element) else { return }
            hands.press(at: element.center, in: element.window, modifiers, clicks: clicks)
        }

        /// Prvek je vidět a nic nad ním není.
        private func reachable(_ element: ClickElement) -> Bool {
            guard element.enabled else { return hands.check("“\(element.name)” is enabled", false) }
            if element.reveal() { hands.wait(0.3) }
            let bounds = element.window.contentView?.superview?.bounds ?? .zero
            return bounds.contains(element.center)
                || hands.check("“\(element.name)” is in the window", false, element.frame)
        }

        /// Záložka requestu, za názvem může mít počet. V nastavení úrovní je to přepínač.
        func section(_ name: String) { click(name, model.scopeSettings == nil ? .button : .radioButton) }

        /// Vybere řádek v seznamu SwiftUI. Na umělé kliknutí ani šipky nereaguje, výběr se proto nastaví přímo.
        func select(_ name: String) {
            guard let view = hands.front?.contentView,
                let list = ClickHands.views(NSTableView.self, in: view).first,
                let row = all(name, .staticText).map({ list.row(at: list.convert($0.center, from: nil)) })
                    .first(where: { $0 >= 0 })
            else {
                check("the list has “\(name)”", false)
                return
            }
            list.selectRowIndexes([row], byExtendingSelection: false)
            hands.wait(0.4)
            check("“\(name)” is selected", list.selectedRow == row, list.selectedRow)
        }

        func choose(_ title: String, in element: ClickElement?) {
            guard let element else { return check("the menu with “\(title)” is there", false) }
            guard reachable(element) else { return }
            menus.choose([title], at: element.center, in: element.window)
        }

        // MARK: Pole

        /// Upravitelná pole předního okna po řádcích shora dolů, v řádku zleva.
        func fields() -> [[NSTextField]] {
            guard let view = hands.front?.contentView else { return [] }
            let found = ClickHands.views(NSTextField.self, in: view)
                .filter { $0.isEditable && !$0.isHiddenOrHasHiddenAncestor && !$0.visibleRect.isEmpty }
                .map { ($0, $0.convert($0.bounds, to: nil)) }
                .sorted { $0.1.midY > $1.1.midY }
            var rows: [[(NSTextField, NSRect)]] = []
            for item in found {
                if let last = rows.last?.first, abs(last.1.midY - item.1.midY) < 8 {
                    rows[rows.count - 1].append(item)
                } else {
                    rows.append([item])
                }
            }
            return rows.map { row in row.sorted { $0.1.minX < $1.1.minX }.map(\.0) }
        }

        /// Prázdný řádek na konci tabulky, psaní do něj přidá nový.
        func newRow() -> [NSTextField]? {
            func isNew(_ row: [NSTextField]) -> Bool {
                let hint = row.first?.placeholderAttributedString?.string ?? row.first?.placeholderString
                return hint == "Name" && row.first?.stringValue.isEmpty == true
            }
            _ = hands.until(2) { fields().contains(where: isNew) }
            return fields().last(where: isNew)
        }

        /// Řádek tabulky s daným názvem.
        func row(_ name: String) -> [NSTextField]? {
            _ = hands.until(2) { fields().contains { $0.first?.stringValue == name } }
            return fields().last { $0.first?.stringValue == name }
        }

        /// Přidá do tabulky řádek.
        func add(_ name: String, _ value: String) {
            type(name, in: newRow()?.first)
            type(value, in: row(name)?.dropFirst().first)
        }

        /// Klikne na tlačítko nebo přepínač v řádku tabulky.
        func click(_ name: String, inRow row: String) {
            guard let field = self.row(row)?.first, let window = field.window else {
                check("the row “\(row)” is there", false)
                return
            }
            let y = field.convert(NSPoint(x: 0, y: field.bounds.midY), to: nil).y
            let found = all(name).first { abs($0.center.y - y) < 10 }
            guard let found, reachable(found) else {
                check("the row “\(row)” has “\(name)”", false)
                return
            }
            hands.press(at: found.center, in: window)
        }

        /// Pole vpravo od popisku.
        func field(_ label: String) -> NSTextField? {
            guard let text = find(label, .staticText) else { return nil }
            return fields().joined().first {
                let frame = $0.convert($0.bounds, to: nil)
                return abs(frame.midY - text.frame.midY) < 12 && frame.minX > text.frame.minX
            }
        }

        /// Klikne do pole a přepíše ho.
        func type(_ text: String, in field: NSTextField?) {
            guard let field, let window = field.window else {
                check("the field for “\(text)” is there", false)
                return
            }
            let frame = field.convert(field.visibleRect, to: nil)
            hands.press(at: NSPoint(x: frame.midX, y: frame.midY), in: window)
            // Texty berou myš gesty, která umělé události nespustí. Že nic nepřekáží, už je ověřené.
            if field.currentEditor() == nil { window.makeFirstResponder(field) }
            hands.key("a", .command)
            if text.isEmpty { hands.key(kVK_Delete) } else { hands.write(text) }
        }

        // MARK: Projekt a odpovědi

        func file(_ path: String) -> String {
            (try? String(contentsOf: folder.appending(path: "project/" + path), encoding: .utf8)) ?? ""
        }

        var outline: TreeOutline? {
            hands.front?.contentView.flatMap { ClickHands.views(TreeOutline.self, in: $0).first }
        }

        /// Názvy viditelných řádků stromu.
        var rows: [String] {
            guard let outline else { return [] }
            return (0..<outline.numberOfRows).compactMap { (outline.item(atRow: $0) as? TreeItem)?.node.name }
        }

        /// Místo názvu ve stromu.
        func place(_ name: String) -> NSPoint? {
            _ = hands.until(3) { rows.contains(name) }
            guard let outline, let row = rows.firstIndex(of: name),
                let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView,
                let text = cell.textField
            else {
                check("the tree has “\(name)”", false, rows)
                return nil
            }
            return text.convert(NSPoint(x: text.bounds.midX, y: text.bounds.midY), to: nil)
        }

        func click(inTree name: String, _ modifiers: NSEvent.ModifierFlags = [], clicks: Int = 1) {
            guard let point = place(name), let window = hands.front else { return }
            hands.press(at: point, in: window, modifiers, clicks: clicks)
        }

        func choose(_ path: String..., inTree name: String) {
            guard let point = place(name), let window = hands.front else { return }
            menus.choose(path, at: point, in: window, with: .rightMouseDown)
        }

        /// Otevře request kliknutím ve stromu, složku předtím rozbalí dvojklikem.
        func open(_ name: String, in parent: String? = nil) {
            if let parent, !rows.contains(name) { click(inTree: parent, clicks: 2) }
            click(inTree: name)
            check("“\(name)” opens by a click", hands.until(2) { model.tabs.active?.draft.name == name })
        }

        struct Echo: Decodable {
            var path = ""
            var port = 0
            var body = ""
            var headers: [String: String] = [:]
        }

        var run: RunStore.Run? { model.tabs.active.flatMap { model.runs.run($0.id) } }

        /// Odešle aktivní request a vrátí, co server dostal.
        func send() -> Echo? {
            click("Send")
            return received()
        }

        func received() -> Echo? {
            _ = hands.until(6) { run?.running == false }
            return run?.body.flatMap { try? JSONDecoder().decode(Echo.self, from: Data($0.text.utf8)) }
        }

        var state: String {
            guard let run else { return "no run" }
            let error = run.error.map { "\($0)" } ?? ""
            return "\(run.running) \(error) \(run.body?.text.prefix(200) ?? "")"
        }
    }
#endif
