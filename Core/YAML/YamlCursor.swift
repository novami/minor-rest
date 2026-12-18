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

    let bytes: [UInt8]
    let lines: [Range<Int>]
    var row = 0
    var col = 0
    /// Kotvené hodnoty už přečtené části dokumentu. Alias dostává jejich kopii.
    var anchors: [String: YamlTree] = [:]
    /// Počet uzlů, které kotva představuje při rozvinutí (včetně vnořených aliasů).
    var anchorCost: [String: Int] = [:]
    /// Aktuální hloubka vnoření uzlů.
    var depth = 0
    /// Práce parseru: načtené uzly plus uzly přidané rozvinutím aliasů.
    var work = 0
    let workLimit: Int

    /// Mez hloubky. Blokové vnoření při 512 úrovních přetekla zásobník vlákna 512 KB (měřeno, asi 270 úrovní),
    /// proto 128 s rezervou. Reálné dokumenty mají hloubku v jednotkách až desítkách.
    static let maxDepth = 128

    init(text: String) {
        var data = Array(text.utf8)
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { data.removeFirst(3) }
        Self.normalizeLoneCR(&data)
        // Limit práce: nejméně milion uzlů, u velkých vstupů dva uzly na bajt
        workLimit = max(1_000_000, 2 * data.count)
        var ranges: [Range<Int>] = []
        var start = 0
        for (index, ch) in data.enumerated() where ch == YamlReader.lf {
            ranges.append(start..<YamlReader.lineEnd(data, start, index))
            start = index + 1
        }
        // Za koncovým LF už nevzniká další řádek
        if start < data.count || ranges.isEmpty {
            ranges.append(start..<YamlReader.lineEnd(data, start, data.count))
        }
        bytes = data
        lines = ranges
    }

    /// Osamocené CR (staré konce řádků) se mění na LF, CRLF zůstává a ořízne se až při dělení na řádky.
    private static func normalizeLoneCR(_ data: inout [UInt8]) {
        guard data.contains(cr) else { return }
        for index in data.indices where data[index] == cr {
            if index + 1 < data.count && data[index + 1] == lf { continue }
            data[index] = lf
        }
    }

    /// Konec řádku bez CR před LF.
    private static func lineEnd(_ data: [UInt8], _ start: Int, _ end: Int) -> Int {
        end > start && data[end - 1] == cr ? end - 1 : end
    }

    /// Text z UTF-8 bajtů. Vstup vzniká z platného textu, proto nenastane prázdný výsledek.
    static func text(_ bytes: some Collection<UInt8>) -> String {
        String(bytes: bytes, encoding: .utf8) ?? ""
    }

    func byte(_ rowIndex: Int, _ column: Int) -> UInt8? {
        let line = lines[rowIndex]
        return column < line.count ? bytes[line.lowerBound + column] : nil
    }

    func lineLength(_ rowIndex: Int) -> Int { lines[rowIndex].count }

    func slice(_ rowIndex: Int, _ from: Int, _ to: Int) -> String {
        let base = lines[rowIndex].lowerBound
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

    /// Plain skalár nesmí začínat `@`, `` ` `` nebo `%`, stejně jako u Yams. Uvnitř textu jsou povolené.
    func checkPlainStart(_ rowIndex: Int, _ column: Int) throws {
        guard let ch = byte(rowIndex, column), ch == Self.at || ch == Self.backtick || ch == Self.percent else {
            return
        }
        throw error("plain skalár nesmí začínat znakem \(Character(Unicode.Scalar(ch)))", row: rowIndex, col: column)
    }

    func isBlankLine(_ rowIndex: Int) -> Bool {
        bytes[lines[rowIndex]].allSatisfy { $0 == Self.space || $0 == Self.tab }
    }

    /// Chyba s pozicí. Sloupec se počítá ve znacích, ne v bajtech. Za zprávou je úryvek řádku (max 60 znaků).
    func error(_ message: String, row rowIndex: Int? = nil, col column: Int? = nil) -> CoreError {
        let line = min(rowIndex ?? row, lines.count - 1)
        let range = lines[line]
        let offset = min(column ?? col, range.count)
        let prefix = Self.text(bytes[range.lowerBound..<(range.lowerBound + offset)])
        let content = Self.text(bytes[range])
        let snippet = content.count > 60 ? String(content.prefix(59)) + "…" : content
        return CoreError(.yamlInvalid,
                         "řádek \(line + 1), sloupec \(prefix.unicodeScalars.count + 1): \(message), „\(snippet)“")
    }

    /// Řídicí znaky kromě tabulátoru nejsou v YAML povolené.
    func checkCharacters() throws {
        for rowIndex in lines.indices {
            for column in 0..<lineLength(rowIndex) {
                guard let ch = byte(rowIndex, column) else { break }
                if (ch < 0x20 && ch != Self.tab) || ch == 0x7F {
                    throw error("nepovolený řídicí znak", row: rowIndex, col: column)
                }
            }
        }
    }

    /// Hloubka vnoření se počítá při každém uzlu, aby hluboký vstup skončil chybou místo přetečení zásobníku.
    mutating func enterNode() throws {
        depth += 1
        guard depth <= Self.maxDepth else { throw error("příliš hluboké vnoření (max \(Self.maxDepth))") }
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
        if let tabAt { throw error("tab v odsazení není povolen", row: rowIndex, col: tabAt) }
        return column
    }

    /// Další řádek s obsahem za `rowIndex` a jeho odsazení.
    func nextContent(after rowIndex: Int) throws -> (row: Int, indent: Int)? {
        var next = rowIndex + 1
        while next < lines.count {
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
            if ch == Self.colon { return isSeparator(byte(rowIndex, i + 1)) }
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
