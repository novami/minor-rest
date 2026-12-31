import SwiftUI

/// Tabulka `název / hodnota / popis` (query, path, headers…): psaní do posledního („duch“) řádku přidá řádek,
/// pořadí se mění přetažením za úchyt, Hromadná úprava = text `název: hodnota` (`//` = vypnutý).
/// `fixed` = path parametry (názvy z URL: bez přidávání, mazání, vypínání a přetahování).
/// Hromadná úprava jen pro `KeyValue`; `valueCell` nahradí pole hodnoty (multipart: text/soubor).
struct KvEditor<Row: KvRow>: View {
    @Environment(\.appFonts) private var fonts
    var title: String?
    @Binding var rows: [Row]
    var fixed = false
    var allowBare = false
    var names: [String] = []
    var valuesFor: ((String) -> [String])?
    var noteTitle = t("kv.description")
    var valueCell: ((Binding<Row>, _ ghost: Bool) -> AnyView)?
    /// Hlavičky: zámeček u hodnoty, zamčená hodnota se skrývá.
    var lockable = false
    /// Zobrazení zamčených hodnot řízené zvenku, `nil` = vlastní přepínač nad tabulkou.
    var reveal: Bool?

    @State private var ownReveal = false
    /// Rozepsané pole se nepřepíná mezi skrytým a viditelným, ztratilo by fokus.
    @State private var plainEditing: Int?
    @FocusState private var secureEditing: Int?
    @State private var bulk: String?
    @State private var bulkBase: [KeyValue] = []
    @State private var dragging: Int?
    @State private var dropLine: Int?
    /// Podíly šířky sloupců název a hodnota (popis = zbytek), společné pro všechny tabulky.
    @AppStorage("kv.nameShare") private var nameShare = 0.3
    @AppStorage("kv.valueShare") private var valueShare = 0.4
    @State private var columnsWidth: CGFloat = 0
    @State private var dragShares: (name: Double, value: Double)?

    private var columns: KvColumns { KvColumns(name: nameShare, value: valueShare, compact: fixed) }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.xxs) {
            toolbar
            if let bulk {
                TextEditor(
                    text: Binding(
                        get: { bulk },
                        set: { text in
                            self.bulk = text
                            rows =
                                KVBulk.parse(text, prev: bulkBase + (rows as? [KeyValue] ?? []), allowBare: allowBare)
                                as? [Row] ?? rows
                        })
                )
                .font(fonts.code)
                .frame(minHeight: 120)
                .overlay(RoundedRectangle(cornerRadius: Metrics.radius).stroke(.separator))
                Text(t("kv.bulkHint")).font(fonts.small).foregroundStyle(.secondary)
            } else {
                table
            }
        }
    }

    private var toolbar: some View {
        HStack {
            if let title { Text(title).font(fonts.ui.bold()) }
            Spacer()
            if reveal == nil, lockable, bulk == nil, rows.contains(where: \.isLocked) {
                Button(t(ownReveal ? "kv.hideSecrets" : "kv.showSecrets")) { ownReveal.toggle() }
                    .buttonStyle(.link)
                    .font(fonts.small)
            }
            if !fixed, Row.self == KeyValue.self {
                Button(bulk == nil ? t("kv.bulk") : t("kv.table")) {
                    if bulk == nil {
                        bulkBase = rows as? [KeyValue] ?? []
                        bulk = KVBulk.text(bulkBase, hideSecrets: lockable && !(reveal ?? ownReveal))
                    } else {
                        bulk = nil
                    }
                }
                .buttonStyle(.link)
                .font(fonts.small)
            }
        }
    }

    private var table: some View {
        VStack(spacing: 0) {
            header
            ForEach(0..<(rows.count + (fixed ? 0 : 1)), id: \.self) { row($0) }
        }
    }

    private var header: some View {
        columns {
            Color.clear
            headerCell(t("kv.name"))
            headerCell(t("kv.value")).overlay(alignment: .leading) { resizeHandle(first: true) }
            headerCell(noteTitle).overlay(alignment: .leading) { resizeHandle(first: false) }
            Color.clear
        }
        .frame(height: 22)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { columnsWidth = $0 - columns.edge }
        .font(fonts.small)
        .foregroundStyle(.secondary)
    }

    private func headerCell(_ title: String) -> some View {
        Text(title).lineLimit(1).padding(.horizontal, kvTextInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    /// Tažení hranice sloupců: `first` = název | hodnota, jinak hodnota | popis.
    private func resizeHandle(first: Bool) -> some View {
        Color.clear
            .frame(width: 9)
            .contentShape(Rectangle())
            .offset(x: -4)
            .pointerStyle(.columnResize)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        guard columnsWidth > 0 else { return }
                        let start = dragShares ?? (nameShare, valueShare)
                        dragShares = start
                        let delta = drag.translation.width / columnsWidth
                        let min = KvColumns.minShare
                        if first {
                            let both = start.name + start.value
                            nameShare = Swift.min(Swift.max(start.name + delta, min), both - min)
                            valueShare = both - nameShare
                        } else {
                            valueShare = Swift.min(Swift.max(start.value + delta, min), 1 - start.name - min)
                        }
                    }
                    .onEnded { _ in dragShares = nil })
    }

    @ViewBuilder
    private func row(_ i: Int) -> some View {
        let ghost = i >= rows.count
        let res = binding(i)
        columns {
            HStack(spacing: Metrics.sm) {
                if !fixed { rowControls(i, res, ghost: ghost) }
            }
            .padding(.leading, Metrics.sm)
            cell { nameCell(res, ghost: ghost) }
            cell { valueField(i, res, ghost: ghost) }
            cell {
                TextField("", text: res.note, prompt: ghost ? Text(noteTitle).foregroundStyle(.tertiary) : nil)
                    .textFieldStyle(.roundedBorder)
                    .font(fonts.ui)
            }
            HStack {
                if !fixed { deleteButton(i, ghost: ghost) }
            }
            .frame(maxWidth: .infinity)
        }
        .frame(height: kvRowHeight)
        .opacity(res.wrappedValue.enabled || ghost ? 1 : 0.55)
        .overlay(alignment: .top) { dropIndicator(i) }
        .overlay(alignment: .bottom) { if i == rows.count - 1 { dropIndicator(rows.count) } }
        .onDrop(
            of: [.text],
            delegate: RowDrop(
                index: i, count: rows.count, height: kvRowHeight,
                dragging: $dragging, line: $dropLine, move: move))
    }

    private func cell(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .padding(.horizontal, kvFieldGap)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    /// Úchyt pro přetažení a přepínač zapnutí.
    @ViewBuilder
    private func rowControls(_ i: Int, _ res: Binding<Row>, ghost: Bool) -> some View {
        Image(systemName: "line.3.horizontal")
            .foregroundStyle(.tertiary)
            .frame(width: 12)
            .opacity(ghost ? 0 : 1)
            .help(t("kv.drag"))
            .onDrag {
                dragging = i
                return NSItemProvider(object: "minorrest-kv-\(i)" as NSString)
            }
        Toggle("", isOn: res.enabled).labelsHidden().toggleStyle(.checkbox)
            .frame(width: 16).opacity(ghost ? 0 : 1).disabled(ghost)
    }

    @ViewBuilder
    private func nameCell(_ res: Binding<Row>, ghost: Bool) -> some View {
        if fixed {
            Text(res.wrappedValue.name).font(fonts.code).padding(.horizontal, kvTextInset - kvFieldGap)
        } else {
            VarField(
                text: res.name, placeholder: ghost ? t("kv.name") : "", font: fonts.codeNSFont,
                completions: names.isEmpty ? nil : { HeaderHints.complete($0, in: names) }
            )
        }
    }

    @ViewBuilder
    private func valueField(_ i: Int, _ res: Binding<Row>, ghost: Bool) -> some View {
        if let valueCell {
            valueCell(res, ghost)
        } else if lockable {
            HStack(spacing: Metrics.xs) {
                if !(reveal ?? ownReveal), secureEditing == i || (res.wrappedValue.isMasked && plainEditing != i) {
                    SecureField("", text: res.value).textFieldStyle(.roundedBorder).font(fonts.code)
                        .focused($secureEditing, equals: i)
                } else {
                    plainValue(res, ghost: ghost) { editing in
                        if editing { plainEditing = i } else if plainEditing == i { plainEditing = nil }
                    }
                }
                lockButton(res, ghost: ghost)
            }
        } else {
            plainValue(res, ghost: ghost)
        }
    }

    private func lockButton(_ res: Binding<Row>, ghost: Bool) -> some View {
        let row = res.wrappedValue
        return Toggle(isOn: res.locked) { Image(systemName: row.isLocked ? "lock.fill" : "lock.open") }
            .toggleStyle(.button).buttonStyle(.borderless)
            .frame(width: 20).opacity(ghost ? 0 : 1)
            .disabled(ghost || row.isLockedByName)
            .iconHelp(t(row.isLockedByName ? "kv.lockedByName" : "envs.secret"))
    }

    private func plainValue(_ res: Binding<Row>, ghost: Bool, onEditing: ((Bool) -> Void)? = nil) -> some View {
        VarField(
            text: res.value, placeholder: ghost ? t("kv.value") : "", font: fonts.codeNSFont, onEditing: onEditing,
            completions: valuesFor.map { fn in
                { [name = res.wrappedValue.name] in HeaderHints.complete($0, in: fn(name)) }
            })
    }

    private func deleteButton(_ i: Int, ghost: Bool) -> some View {
        Button {
            rows.remove(at: i)
        } label: {
            Image(systemName: "xmark")
        }
        .buttonStyle(.borderless)
        .frame(width: 16)
        .foregroundStyle(.secondary)
        .iconHelp(t("kv.delete"))
        .opacity(ghost ? 0 : 1)
        .disabled(ghost)
    }

    @ViewBuilder
    private func dropIndicator(_ line: Int) -> some View {
        if dropLine == line {
            Rectangle().fill(Color.accentColor).frame(height: 2).offset(y: line == rows.count ? 1 : -1)
        }
    }

    /// Duch řádek se stane skutečným při prvním neprázdném zápisu (stejný index → pole neztratí fokus).
    private func binding(_ i: Int) -> Binding<Row> {
        Binding(
            get: { i < rows.count ? rows[i] : Row() },
            set: { val in
                if i < rows.count { rows[i] = val } else if val != Row() { rows.append(val) }
            })
    }

    /// Přesun řádku `from` před pozici `line` (0…count).
    private func move(_ from: Int, _ line: Int) {
        guard from < rows.count, line != from, line != from + 1 else { return }
        rows.move(fromOffsets: [from], toOffset: line)
    }
}

/// Rozložení řádku tabulky: úchyt s přepínačem, název, hodnota, popis, smazání.
private struct KvColumns: Layout {
    static let leading: CGFloat = 46
    static let trailing: CGFloat = 26
    static let minShare = 0.15

    let name: Double
    let value: Double
    /// Bez úchytu a mazání (path parametry): tabulka začíná na začátku řádku.
    var compact = false

    var lead: CGFloat { compact ? 0 : Self.leading }
    var trail: CGFloat { compact ? 0 : Self.trailing }
    var edge: CGFloat { lead + trail }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.replacingUnspecifiedDimensions().width, height: proposal.height ?? kvRowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let flexible = max(bounds.width - edge, 0)
        let widths = [
            lead, flexible * name, flexible * value, flexible * max(1 - name - value, 0), trail
        ]
        var x = bounds.minX
        for (view, width) in zip(subviews, widths) {
            view.place(
                at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width
        }
    }
}

/// Řádek tabulky; `note` = třetí sloupec (popis, u multipart Content-Type).
nonisolated private let kvRowHeight: CGFloat = 28
/// Polovina mezery mezi poli sousedních sloupců.
nonisolated private let kvFieldGap: CGFloat = 3
/// Odsazení nadpisu sloupce, aby lícoval s textem v poli pod ním.
nonisolated private let kvTextInset: CGFloat = 9

protocol KvRow: Equatable {
    init()
    var name: String { get set }
    var value: String { get set }
    var enabled: Bool { get set }
    var note: String { get set }
    var locked: Bool { get set }
    /// Zamčené zámečkem nebo podle názvu.
    var isLocked: Bool { get }
    var isLockedByName: Bool { get }
    /// Zamčená hodnota, která není jen odkazem na proměnnou.
    var isMasked: Bool { get }
}

extension KvRow {
    var isLocked: Bool { false }
    var isLockedByName: Bool { false }
    var isMasked: Bool { false }
}

extension KeyValue: KvRow {
    init() { self.init(name: "") }
    var note: String {
        get { description }
        set { description = newValue }
    }
    var locked: Bool {
        get { secret }
        set { secret = newValue }
    }
    var isLocked: Bool { isSecret }
    var isLockedByName: Bool { isSensitiveName }
    var isMasked: Bool { isSecret && hasLiteralSecret }
}

extension MultipartPart: KvRow {
    init() { self.init(name: "") }
    /// Zámeček mají jen hlavičky.
    var locked: Bool {
        get { false }
        set { _ = newValue }
    }
    var note: String {
        get { contentType }
        set { contentType = newValue }
    }
}

/// Přetažení řádku: horní polovina řádku = čára před ním, dolní = za ním (jen řádky tohoto editoru).
private struct RowDrop: DropDelegate {
    let index: Int
    let count: Int
    let height: CGFloat
    @Binding var dragging: Int?
    @Binding var line: Int?
    let move: (Int, Int) -> Void

    private func target(_ info: DropInfo) -> Int {
        min(info.location.y < height / 2 ? index : index + 1, count)
    }

    func validateDrop(info: DropInfo) -> Bool { dragging != nil && index <= count }

    func dropEntered(info: DropInfo) { line = target(info) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        line = target(info)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) { line = nil }

    func performDrop(info: DropInfo) -> Bool {
        defer {
            dragging = nil
            line = nil
        }
        guard let from = dragging else { return false }
        move(from, target(info))
        return true
    }
}
