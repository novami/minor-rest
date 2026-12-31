nonisolated extension YamlReader {
    /// Flow sekvence `[...]` nebo mapa `{...}`. Kurzor skončí za uzavírací závorkou.
    mutating func parseFlow() throws -> UInt32 {
        if byte(row, col) == Self.openSquare {
            return try parseFlowSequence()
        }
        return try parseFlowMapping()
    }

    private mutating func parseFlowSequence() throws -> UInt32 {
        col += 1
        let base = stack.count
        skipFlowSpace()
        while byte(row, col) != Self.closeSquare {
            let item = try parseFlowSequenceItem()
            stack.append(item)
            skipFlowSpace()
            guard let ch = byte(row, col), ch == Self.comma || ch == Self.closeSquare else {
                throw error("expected a comma or ']'")
            }
            if ch == Self.comma { col += 1 }
            skipFlowSpace()
        }
        col += 1
        return sequence(from: base)
    }

    /// Položka sekvence. Dvojice `klíč: hodnota` se převede na mapu o jednom páru.
    private mutating func parseFlowSequenceItem() throws -> UInt32 {
        skipFlowExplicitKey()
        let node = try parseFlowNode()
        skipFlowSpace()
        guard byte(row, col) == Self.colon else { return node }
        col += 1
        skipFlowSpace()
        let value = try parseFlowValue()
        return arena.addCollection(.mapping, [scalarKey(node), value])
    }

    private mutating func parseFlowMapping() throws -> UInt32 {
        col += 1
        let base = stack.count
        var seen: Set<String>?
        skipFlowSpace()
        while byte(row, col) != Self.closeCurly {
            skipFlowExplicitKey()
            let keyRow = row
            let keyCol = col
            let keyNode = try parseFlowNode()
            skipFlowSpace()
            var value: UInt32?
            if byte(row, col) == Self.colon {
                col += 1
                skipFlowSpace()
                value = try parseFlowValue()
                skipFlowSpace()
            }
            let key = scalarKey(keyNode)
            try checkDuplicate(key, base: base, seen: &seen, row: keyRow, col: keyCol)
            stack.append(key)
            // Prázdná hodnota se vytváří jen tehdy, když chybí, aby v úložišti nezůstaly nepoužité uzly
            stack.append(value ?? scalar(""))
            guard let ch = byte(row, col), ch == Self.comma || ch == Self.closeCurly else {
                throw error("expected a comma or '}'")
            }
            if ch == Self.comma { col += 1 }
            skipFlowSpace()
        }
        col += 1
        return mapping(from: base)
    }

    /// Explicitní `? ` ve flow kolekci se přeskočí, klíč se pak čte jako implicitní.
    private mutating func skipFlowExplicitKey() {
        guard byte(row, col) == UInt8(ascii: "?"), isSeparator(byte(row, col + 1)) else { return }
        col += 1
        skipFlowSpace()
    }

    /// Hodnota za klíčem. Prázdná hodnota (před `,`, `]` nebo `}`) je plain `""`.
    private mutating func parseFlowValue() throws -> UInt32 {
        guard let ch = byte(row, col), ch != Self.comma, ch != Self.closeSquare, ch != Self.closeCurly else {
            return scalar("")
        }
        return try parseFlowNode()
    }

    private mutating func parseFlowNode() throws -> UInt32 {
        try enterNode()
        defer { depth -= 1 }
        work += 1
        guard let ch = byte(row, col) else { throw error("unterminated flow collection") }
        switch ch {
        case Self.openSquare, Self.openCurly:
            return try parseFlow()
        case Self.doubleQuote, Self.singleQuote:
            let style: ScalarStyle = ch == Self.doubleQuote ? .doubleQuoted : .singleQuoted
            let text = try readQuoted()
            return scalar(text, style)
        case Self.star:
            return try parseAlias()
        case Self.amp, Self.bang:
            let props = try readProperties()
            skipFlowSpace()
            let base = depth
            let outerPeak = peak
            peak = depth
            let value = try parseFlowValue()
            let height = peak - base
            peak = max(outerPeak, peak)
            return applyProperties(props, to: value, height: height)
        case Self.comma, Self.closeSquare, Self.closeCurly:
            throw error("empty item in a flow collection")
        default:
            try checkPlainStart(row, col)
            return try parseFlowPlain()
        }
    }

    /// Plain skalár ve flow kontextu. Může přes více řádků, zalomení se spojí mezerou
    /// a prázdné řádky se převedou na `\n`. Končí indikátorem, `: `, komentářem nebo koncem kolekce.
    private mutating func parseFlowPlain() throws -> UInt32 {
        var text = ""
        while true {
            let start = col
            let (end, comment) = flowPlainEnd(from: start)
            var trimmed = end
            while trimmed > start && isWhitespace(byte(row, trimmed - 1)) { trimmed -= 1 }
            text += slice(row, start, trimmed)
            col = end
            if comment {
                col = lineLength(row)
                break
            }
            let breaks = skipFlowSpace()
            if breaks == 0 || flowStops(at: col) { break }
            // Uvozovka na novém řádku bývá JSON s komentářem `//`, nejde o pokračování skaláru
            if byte(row, col) == Self.doubleQuote || byte(row, col) == Self.singleQuote {
                throw error("quote on a new line in a flow collection")
            }
            text += breaks == 1 ? " " : String(repeating: "\n", count: breaks - 1)
        }
        return scalar(text)
    }

    /// Konec úseku plain skaláru na řádku. `comment` říká, že úsek končí komentářem.
    private func flowPlainEnd(from column: Int) -> (end: Int, comment: Bool) {
        var i = column
        while let ch = byte(row, i), !flowStops(at: i) {
            if ch == Self.hash && i > column && isWhitespace(byte(row, i - 1)) {
                return (i, true)
            }
            i += 1
        }
        return (i, false)
    }

    /// Na této pozici končí plain skalár ve flow kontextu.
    private func flowStops(at column: Int) -> Bool {
        guard let ch = byte(row, column) else { return true }
        return isFlowIndicator(ch) || (ch == Self.colon && isFlowColonEnd(byte(row, column + 1)))
    }

    /// Přeskočí mezery, zalomení řádků a komentáře. Vrací počet zalomení, která přeskočil.
    @discardableResult
    mutating func skipFlowSpace() -> Int {
        var breaks = 0
        while true {
            skipBlanks()
            if byte(row, col) == Self.hash {
                col = lineLength(row)
            }
            if col < lineLength(row) || row + 1 >= lineCount {
                return breaks
            }
            row += 1
            col = 0
            breaks += 1
        }
    }
}
