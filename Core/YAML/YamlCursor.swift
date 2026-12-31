import Foundation

/// Stav parseru nad UTF-8 bajty. Kurzor `(row, col)` ukazuje na další čtený znak,
/// `col` je bajtový offset v řádku. Po každém uzlu je kurzor na konci jeho posledního řádku.
nonisolated struct YamlReader {
    static let lf: UInt8 = 0x0A
    static let cr: UInt8 = 0x0D
    static let tab: UInt8 = 0x09
    static let space: UInt8 = 0x20
    static let plus: UInt8 = 0x2B
    static let dash: UInt8 = 0x2D
    static let dot: UInt8 = 0x2E
    static let percent: UInt8 = 0x25
    static let colon: UInt8 = 0x3A
    static let hash: UInt8 = 0x23
    static let doubleQuote: UInt8 = 0x22
    static let singleQuote: UInt8 = 0x27
    static let backslash: UInt8 = 0x5C
    static let comma: UInt8 = 0x2C
    static let amp: UInt8 = 0x26
    static let star: UInt8 = 0x2A
    static let bang: UInt8 = 0x21
    static let openSquare: UInt8 = 0x5B
    static let closeSquare: UInt8 = 0x5D
    static let openCurly: UInt8 = 0x7B
    static let closeCurly: UInt8 = 0x7D
    static let at: UInt8 = 0x40
    static let backtick: UInt8 = 0x60

    /// Bajty vstupu bez BOM a bez CR. Ukazují do paměti, kterou drží `YamlParser`, reader je nesmí přežít.
    let bytes: UnsafeBufferPointer<UInt8>
    /// Začátky řádků. Konec řádku `r` je `lineStarts[r + 1] - 1`, poslední položka je vždy za koncem řádku.
    let lineStarts: [UInt32]
    /// Dokument končí koncem řádku. Bez něj je poslední řádek bez LF.
    let endsWithBreak: Bool
    /// Vstup obsahuje CR, který se musí odstranit před čtením (viz `YamlParser`).
    let hasCR: Bool
    /// Index prvního nepovoleného řídicího znaku.
    let firstControl: Int?
    var row = 0
    var col = 0
    /// Kotvené hodnoty už přečtené části dokumentu. Alias dostává odkaz na stejný uzel.
    var anchors: [String: YamlAnchor] = [:]
    /// Uzly stavěné do úložiště. Výsledný strom je jen odkaz na jeden z nich.
    var arena = YamlArena()
    /// Rozpracované potomky otevřených sekvencí a map. Kolekce si bere svůj úsek od `base` a při uzavření ho uvolní.
    /// U map jsou klíče na sudých pozicích úseku, hodnoty na lichých.
    var stack: [UInt32] = []
    /// Aktuální hloubka vnoření uzlů.
    var depth = 0
    /// Největší hloubka dosažená od posledního začátku kotvené hodnoty. Měří výšku podstromu kotvy.
    var peak = 0
    /// Práce parseru: načtené uzly plus uzly přidané rozvinutím aliasů.
    var work = 0
    let workLimit: Int

    /// Mez hloubky. Debug build na vlákně se zásobníkem 512 KB přetekl při asi 115 úrovních (sekvence `- `),
    /// proto 64 s rezervou. Reálné dokumenty mají hloubku v jednotkách až desítkách.
    static let maxDepth = 64

    /// Do tohoto počtu klíčů se duplicita hledá lineárně, nad ním přes Set.
    static let linearKeyLimit = 8

    /// Jeden průchod vstupem: začátky řádků z LF, výskyt CR a první řídicí znak.
    init(bytes: UnsafeBufferPointer<UInt8>) {
        self.bytes = bytes
        // Limit práce: nejméně milion uzlů, u velkých vstupů dva uzly na bajt
        workLimit = max(1_000_000, 2 * bytes.count)
        var starts: [UInt32] = [0]
        starts.reserveCapacity(bytes.count / 32 + 2)
        var sawCR = false
        var control: Int?
        for (index, ch) in bytes.enumerated() {
            if ch == YamlReader.lf {
                starts.append(UInt32(index + 1))
            } else if ch == YamlReader.cr {
                sawCR = true
            } else if (ch < 0x20 && ch != YamlReader.tab) || ch == 0x7F, control == nil {
                control = index
            }
        }
        hasCR = sawCR
        firstControl = control
        endsWithBreak = bytes.last == YamlReader.lf
        // Za koncovým LF už nevzniká další řádek, jeho začátek je jen sentinel na konci posledního řádku
        if !endsWithBreak { starts.append(UInt32(bytes.count + 1)) }
        lineStarts = starts
        // Odhad podle typického vstupu: zhruba jeden uzel na 12 bajtů. Nepoužité místo se nezaplní a neroste RSS
        arena.nodes.reserveCapacity(bytes.count / 12 + 16)
        arena.links.reserveCapacity(bytes.count / 12 + 16)
        arena.pool.reserveCapacity(bytes.count + 16)
    }

    /// Kopie vstupu s konci řádků jen jako LF. CRLF se zkrátí na LF, osamocené CR se změní na LF.
    static func normalizedLineBreaks(_ bytes: UnsafeBufferPointer<UInt8>) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        for index in bytes.indices {
            let ch = bytes[index]
            if ch == cr {
                if index + 1 < bytes.count && bytes[index + 1] == lf { continue }
                out.append(lf)
            } else {
                out.append(ch)
            }
        }
        return out
    }

    /// Text z UTF-8 bajtů. Vstup vzniká z platného textu, proto je výsledek vždy správný.
    static func text<Bytes: Collection>(_ bytes: Bytes) -> String where Bytes.Element == UInt8 {
        String(unsafeUninitializedCapacity: bytes.count) { buffer in
            _ = buffer.initialize(from: bytes)
            return bytes.count
        }
    }

    /// Počet řádků dokumentu.
    var lineCount: Int { lineStarts.count - 1 }

    /// Bajt na pozici `column` řádku, nil za koncem řádku.
    @inline(__always)
    func byte(_ rowIndex: Int, _ column: Int) -> UInt8? {
        let index = Int(lineStarts[rowIndex]) + column
        return index < Int(lineStarts[rowIndex + 1]) - 1 ? bytes[index] : nil
    }

    func lineLength(_ rowIndex: Int) -> Int {
        Int(lineStarts[rowIndex + 1]) - 1 - Int(lineStarts[rowIndex])
    }

    /// Rozsah bajtů řádku bez konce řádku.
    func lineRange(_ rowIndex: Int) -> Range<Int> {
        Int(lineStarts[rowIndex])..<(Int(lineStarts[rowIndex + 1]) - 1)
    }

    func slice(_ rowIndex: Int, _ from: Int, _ to: Int) -> String {
        let base = Int(lineStarts[rowIndex])
        return Self.text(bytes[(base + from)..<(base + to)])
    }

    func isWhitespace(_ ch: UInt8?) -> Bool { ch == Self.space || ch == Self.tab }

    /// Indikátor flow kontextu: `,[]{}`.
    func isFlowIndicator(_ ch: UInt8) -> Bool {
        ch == Self.comma || ch == Self.openSquare || ch == Self.closeSquare
            || ch == Self.openCurly || ch == Self.closeCurly
    }

    /// Za plain skalárem ve flow kontextu smí být konec řádku, mezera nebo indikátor.
    func isFlowColonEnd(_ ch: UInt8?) -> Bool {
        guard let ch else { return true }
        return isWhitespace(ch) || isFlowIndicator(ch)
    }

    func isSeparator(_ ch: UInt8?) -> Bool { ch == nil || isWhitespace(ch) }

    /// Plain skalár nesmí začínat `@`, `` ` ``, `%` ani `,]}`, stejně jako u Yams. Uvnitř textu jsou povolené.
    func checkPlainStart(_ rowIndex: Int, _ column: Int) throws {
        guard let ch = byte(rowIndex, column), ch == Self.at || ch == Self.backtick || ch == Self.percent
            || ch == Self.comma || ch == Self.closeSquare || ch == Self.closeCurly else {
            return
        }
        throw error("a plain scalar cannot start with '\(Character(Unicode.Scalar(ch)))'", row: rowIndex, col: column)
    }

    func isBlankLine(_ rowIndex: Int) -> Bool {
        bytes[lineRange(rowIndex)].allSatisfy { $0 == Self.space || $0 == Self.tab }
    }

    /// Chyba s pozicí. Sloupec se počítá ve znacích, ne v bajtech. Za zprávou je úryvek řádku (max 60 znaků).
    func error(_ message: String, row rowIndex: Int? = nil, col column: Int? = nil) -> CoreError {
        let line = min(rowIndex ?? row, lineCount - 1)
        let range = lineRange(line)
        let offset = min(column ?? col, range.count)
        let prefix = Self.text(bytes[range.lowerBound..<(range.lowerBound + offset)])
        let content = Self.text(bytes[range])
        let snippet = content.count > 60 ? String(content.prefix(59)) + "…" : content
        return CoreError(.yamlInvalid,
                         "line \(line + 1), column \(prefix.unicodeScalars.count + 1): \(message), \"\(snippet)\"")
    }

    /// Řídicí znaky kromě tabulátoru nejsou v YAML povolené. Pozice se dopočítá z índexu bajtu.
    func checkCharacters() throws {
        guard let index = firstControl else { return }
        var low = 0
        var high = lineCount - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if Int(lineStarts[middle]) <= index { low = middle } else { high = middle - 1 }
        }
        throw error("control character is not allowed", row: low, col: index - Int(lineStarts[low]))
    }

    /// Hloubka vnoření se počítá při každém uzlu, aby hluboký vstup skončil chybou místo přetečení zásobníku.
    mutating func enterNode() throws {
        depth += 1
        guard depth <= Self.maxDepth else { throw error("nesting too deep, the limit is \(Self.maxDepth)") }
        peak = max(peak, depth)
    }

    mutating func scalar(_ text: String, _ style: ScalarStyle = .plain) -> UInt32 {
        arena.addScalar(text, style)
    }

    /// Sekvence z potomků od `base` na zásobníku. Úsek se po uzavření uvolní.
    mutating func sequence(from base: Int) -> UInt32 {
        let node = arena.addCollection(.sequence, stack[base...])
        stack.removeSubrange(base...)
        return node
    }

    /// Mapa z dvojic klíč, hodnota od `base` na zásobníku.
    mutating func mapping(from base: Int) -> UInt32 {
        let node = arena.addCollection(.mapping, stack[base...])
        stack.removeSubrange(base...)
        return node
    }

    /// Odsazení řádku s obsahem. Nil pro prázdný a komentářový řádek.
    func contentIndent(of rowIndex: Int) throws -> Int? {
        var column = 0
        var tabAt: Int?
        while let ch = byte(rowIndex, column), ch == Self.space || ch == Self.tab {
            if ch == Self.tab && tabAt == nil { tabAt = column }
            column += 1
        }
        guard let first = byte(rowIndex, column), first != Self.hash else { return nil }
        if let tabAt { throw error("tab is not allowed in indentation", row: rowIndex, col: tabAt) }
        return column
    }

    /// Další řádek s obsahem za `rowIndex` a jeho odsazení.
    func nextContent(after rowIndex: Int) throws -> (row: Int, indent: Int)? {
        var next = rowIndex + 1
        while next < lineCount {
            if let indent = try contentIndent(of: next) { return (next, indent) }
            next += 1
        }
        return nil
    }

    /// Značka dokumentu `---` nebo `...` na začátku řádku. Vrací bajt `-` nebo `.`.
    func documentMarker(_ rowIndex: Int) -> UInt8? {
        guard let first = byte(rowIndex, 0), first == Self.dash || first == Self.dot else { return nil }
        guard byte(rowIndex, 1) == first, byte(rowIndex, 2) == first else { return nil }
        let after = byte(rowIndex, 3)
        return (after == nil || isWhitespace(after)) ? first : nil
    }

    /// Od kurzoru jen mezery a komentář nebo konec řádku.
    func restIsBlank(_ rowIndex: Int, _ column: Int) -> Bool {
        var i = column
        while isWhitespace(byte(rowIndex, i)) { i += 1 }
        guard let ch = byte(rowIndex, i) else { return true }
        return ch == Self.hash
    }

    func isSequenceEntry(_ rowIndex: Int, _ column: Int) -> Bool {
        guard byte(rowIndex, column) == Self.dash else { return false }
        return isSeparator(byte(rowIndex, column + 1))
    }

    /// Řádek od `column` začíná klíčem mapy: plain nebo uvozovkový klíč, za ním `:` a mezera nebo konec řádku.
    func isMappingEntry(_ rowIndex: Int, _ column: Int) -> Bool {
        if let quote = byte(rowIndex, column), quote == Self.doubleQuote || quote == Self.singleQuote {
            guard var i = quotedEnd(rowIndex, column) else { return false }
            while isWhitespace(byte(rowIndex, i)) { i += 1 }
            return byte(rowIndex, i) == Self.colon && isSeparator(byte(rowIndex, i + 1))
        }
        var i = column
        while let ch = byte(rowIndex, i) {
            if ch == Self.colon && isSeparator(byte(rowIndex, i + 1)) { return true }
            if ch == Self.hash && i > column && isWhitespace(byte(rowIndex, i - 1)) { return false }
            i += 1
        }
        return false
    }

    /// Index těsně za uzavírající uvozovkou na témže řádku. Nil, když uvozovka není uzavřena.
    func quotedEnd(_ rowIndex: Int, _ column: Int) -> Int? {
        guard let quote = byte(rowIndex, column) else { return nil }
        var i = column + 1
        while let ch = byte(rowIndex, i) {
            if quote == Self.doubleQuote && ch == Self.backslash {
                i += 2
                continue
            }
            if ch == quote {
                if quote == Self.singleQuote && byte(rowIndex, i + 1) == quote {
                    i += 2
                    continue
                }
                return i + 1
            }
            i += 1
        }
        return nil
    }

    mutating func move(to rowIndex: Int, indent column: Int) {
        row = rowIndex
        col = column
    }

    mutating func skipBlanks() {
        while isWhitespace(byte(row, col)) { col += 1 }
    }
}
