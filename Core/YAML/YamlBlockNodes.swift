/// Složený klíč (`[a, b]` nebo `{a: 1}`) přečtený před dvojtečkou, s pozicí začátku.
nonisolated struct YamlFlowKey {
    let node: UInt32
    let row: Int
    let col: Int
}

/// Pár mapy při stavbě: uzel klíče a uzel hodnoty.
typealias YamlEntry = (key: UInt32, value: UInt32)

nonisolated extension YamlReader {
    /// Uzel začínající na kurzoru. `parent` je odsazení rodiče.
    /// `inline` povoluje mapu nebo sekvenci na stejném řádku jako `- ` nebo klíč rodiče.
    /// `inline` false znamená hodnotu klíče mapy, u které smí sekvence začínat na stejném odsazení.
    mutating func parseNode(parent parentIndent: Int, inline: Bool) throws -> UInt32 {
        try enterNode()
        defer { depth -= 1 }
        work += 1
        guard let first = byte(row, col) else { return scalar("") }
        switch first {
        case Self.amp, Self.bang:
            return try parseProperties(parent: parentIndent, inline: inline)
        case Self.openSquare, Self.openCurly:
            return try parseFlowStart(inline: inline)
        case Self.star where !isMappingEntry(row, col):
            let node = try parseAlias()
            return try finishInline(node)
        case UInt8(ascii: "|"), UInt8(ascii: ">"):
            return try parseBlockScalar(parent: parentIndent)
        default:
            return try parseBlockNode(parent: parentIndent, inline: inline)
        }
    }

    /// Uzel bez kotvy, tagu a flow kolekce: sekvence, mapa nebo skalár. Pořadí je důležité,
    /// `- a: b` je sekvence a `? a` je explicitní klíč.
    mutating func parseBlockNode(parent parentIndent: Int, inline: Bool) throws -> UInt32 {
        if isSequenceEntry(row, col) {
            guard inline else { throw error("a nested sequence must start on a new line") }
            return try parseSequence(indent: col)
        }
        if isExplicitKey(row, col) || isMappingEntry(row, col) {
            guard inline else { throw error("a nested mapping must start on a new line") }
            return try parseMapping(indent: col)
        }
        return try parseScalar(parent: parentIndent)
    }

    /// Flow kolekce na začátku uzlu. Pokud za ní následuje `:`, je to mapa se složeným klíčem `[a, b]: c`.
    mutating func parseFlowStart(inline: Bool) throws -> UInt32 {
        let start = col
        let startRow = row
        let node = try parseFlow()
        guard isFlowKeyColon() else { return try finishInline(node) }
        guard inline else { throw error("a nested mapping must start on a new line") }
        return try parseMapping(indent: start, flowKey: YamlFlowKey(node: node, row: startRow, col: start))
    }

    /// Za hodnotou na řádku smí být jen mezery nebo komentář. Kurzor skončí na konci řádku.
    mutating func finishInline(_ node: UInt32) throws -> UInt32 {
        guard restIsBlank(row, col) else { throw error("unexpected character after a value") }
        col = lineLength(row)
        return node
    }

    /// Kotvy a tagy před hodnotou. Mapa na stejném řádku patří prvnímu klíči, proto se kurzor vrací na začátek.
    mutating func parseProperties(parent parentIndent: Int, inline: Bool) throws -> UInt32 {
        let start = col
        let props = try readProperties()
        let isFlow = byte(row, col) == Self.openSquare || byte(row, col) == Self.openCurly
        if !isFlow && isMappingEntry(row, col) {
            guard inline else { throw error("a nested mapping must start on a new line") }
            col = start
            return try parseMapping(indent: start)
        }
        let base = depth
        let outerPeak = peak
        peak = depth
        let node: UInt32
        if restIsBlank(row, col) {
            col = lineLength(row)
            node = try parseBlockValue(parent: parentIndent, sequenceAtSameIndent: !inline)
        } else {
            node = try parseNode(parent: parentIndent, inline: inline)
        }
        let height = peak - base
        peak = max(outerPeak, peak)
        return applyProperties(props, to: node, height: height)
    }

    /// Uvozovkový nebo plain skalár. Za uvozovkami smí být jen komentář.
    mutating func parseScalar(parent parentIndent: Int) throws -> UInt32 {
        guard let first = byte(row, col) else { return scalar("") }
        if first == Self.doubleQuote || first == Self.singleQuote {
            let style: ScalarStyle = first == Self.doubleQuote ? .doubleQuoted : .singleQuoted
            let text = try readQuoted()
            guard restIsBlank(row, col) else { throw error("unexpected character after quotes") }
            col = lineLength(row)
            return scalar(text, style)
        }
        return try parsePlain(parent: parentIndent)
    }

    /// Bloková mapa s klíči na sloupci `mapIndent`. Duplicitní klíč je chyba.
    /// `flowKey` je už přečtený složený klíč, jehož dvojtečka čeká na kurzoru.
    /// Klíč `<<` je obyčejný klíč, merge se neprovádí.
    mutating func parseMapping(indent mapIndent: Int, flowKey: YamlFlowKey? = nil) throws -> UInt32 {
        let base = stack.count
        var seen: Set<String>?
        var pending = flowKey
        while true {
            let keyRow = pending?.row ?? row
            let keyCol = pending?.col ?? col
            let entry: YamlEntry
            if let flow = pending {
                entry = try parseFlowKeyEntry(flow.node, parent: mapIndent)
                pending = nil
            } else {
                entry = try parseMappingEntry(parent: mapIndent)
            }
            try checkDuplicate(entry.key, base: base, seen: &seen, row: keyRow, col: keyCol)
            stack.append(entry.key)
            stack.append(entry.value)
            guard let next = try nextContent(after: row), documentMarker(next.row) == nil else { break }
            if next.indent > mapIndent {
                throw error("unexpected indentation", row: next.row, col: next.indent)
            }
            if next.indent < mapIndent || isSequenceEntry(next.row, next.indent) { break }
            move(to: next.row, indent: next.indent)
        }
        return mapping(from: base)
    }

    /// Kontrola duplicitního klíče mapy. Klíče předchozích párů jsou od `base` na sudých pozicích zásobníku.
    /// Do osmi klíčů se hledá lineárně přímo v poolu, u větší mapy se `seen` postaví jednou a dál se do něj jen vkládá.
    func checkDuplicate(_ key: UInt32, base: Int, seen: inout Set<String>?, row: Int, col: Int) throws {
        let previous = stride(from: base, to: stack.count, by: 2)
        let duplicate: Bool
        if seen == nil && (stack.count - base) / 2 < Self.linearKeyLimit {
            duplicate = previous.contains { arena.sameText(stack[$0], key) }
        } else {
            if seen == nil { seen = Set(previous.map { arena.text(stack[$0]) }) }
            duplicate = seen?.insert(arena.text(key)).inserted == false
        }
        guard duplicate else { return }
        throw error("duplicate key \"\(arena.text(key))\"", row: row, col: col)
    }

    /// Jeden pár bloková mapy: explicitní `? klíč` nebo implicitní `klíč: hodnota`.
    mutating func parseMappingEntry(parent mapIndent: Int) throws -> YamlEntry {
        if isExplicitKey(row, col) {
            col += 1
            skipBlanks()
            let keyNode: UInt32
            if restIsBlank(row, col) {
                col = lineLength(row)
                keyNode = try parseBlockValue(parent: mapIndent, sequenceAtSameIndent: false)
            } else {
                keyNode = try parseNode(parent: mapIndent, inline: true)
            }
            let key = scalarKey(keyNode)
            return (key, try parseExplicitValue(parent: mapIndent))
        }
        if byte(row, col) == Self.openSquare || byte(row, col) == Self.openCurly {
            return try parseFlowKeyEntry(try parseFlow(), parent: mapIndent)
        }
        let key = try parseKey()
        return (key, try parseMappingValue(parent: mapIndent))
    }

    /// Hodnota za `? klíč`. Dvojtečka `:` smí být až na dalším řádku se stejným odsazením jako `?`.
    /// Bez dvojtečky je hodnota prázdná (null).
    mutating func parseExplicitValue(parent mapIndent: Int) throws -> UInt32 {
        guard let next = try nextContent(after: row), next.indent == mapIndent,
              documentMarker(next.row) == nil, byte(next.row, next.indent) == Self.colon,
              isSeparator(byte(next.row, next.indent + 1)) else {
            return scalar("")
        }
        move(to: next.row, indent: next.indent + 1)
        skipBlanks()
        if restIsBlank(row, col) {
            col = lineLength(row)
            return try parseBlockValue(parent: mapIndent, sequenceAtSameIndent: true)
        }
        // Na řádku s `:` smí začínat zanořená mapa nebo sekvence, jako za `- `
        return try parseNode(parent: mapIndent, inline: true)
    }

    /// Dvojtečka a hodnota za složeným klíčem `[...]` nebo `{...}`. Před dvojtečkou mohou být mezery.
    mutating func parseFlowKeyEntry(_ keyNode: UInt32, parent mapIndent: Int) throws -> YamlEntry {
        skipBlanks()
        guard isFlowKeyColon() else { throw error("expected a colon after a complex key") }
        col += 1
        return (scalarKey(keyNode), try parseMappingValue(parent: mapIndent))
    }

    /// Uzel klíče mapy. Skalár se použije přímo, složený klíč se zapíše kompaktním textem do nového skaláru.
    mutating func scalarKey(_ node: UInt32) -> UInt32 {
        arena.kind(node) == .scalar ? node : scalar(arena.compactKey(node))
    }

    /// Za složeným klíčem na stejném řádku následuje `:` a mezera nebo konec řádku. Kurzor se nemění.
    func isFlowKeyColon() -> Bool {
        var i = col
        while isWhitespace(byte(row, i)) { i += 1 }
        return byte(row, i) == Self.colon && isSeparator(byte(row, i + 1))
    }

    /// Bloková sekvence s pomlčkami na sloupci `seqIndent`.
    mutating func parseSequence(indent seqIndent: Int) throws -> UInt32 {
        let base = stack.count
        while true {
            col += 1
            skipBlanks()
            let item = try parseEntry(parent: seqIndent)
            stack.append(item)
            guard let next = try nextContent(after: row), documentMarker(next.row) == nil else { break }
            if next.indent > seqIndent {
                throw error("unexpected indentation", row: next.row, col: next.indent)
            }
            guard next.indent == seqIndent, isSequenceEntry(next.row, seqIndent) else { break }
            move(to: next.row, indent: seqIndent)
        }
        return sequence(from: base)
    }

    /// Položka sekvence za `- ` (kurzor je na prvním znaku za mezerami).
    mutating func parseEntry(parent seqIndent: Int) throws -> UInt32 {
        if restIsBlank(row, col) {
            col = lineLength(row)
            return try parseBlockValue(parent: seqIndent, sequenceAtSameIndent: false)
        }
        return try parseNode(parent: seqIndent, inline: true)
    }

    /// Explicitní klíč `? ` následovaný mezerou nebo koncem řádku.
    func isExplicitKey(_ rowIndex: Int, _ column: Int) -> Bool {
        byte(rowIndex, column) == UInt8(ascii: "?") && isSeparator(byte(rowIndex, column + 1))
    }

    /// Skalární klíč mapy včetně dvojtečky. Kurzor skončí za dvojtečkou. Vrací uzel klíče.
    mutating func parseKey() throws -> UInt32 {
        let props = try readProperties()
        work += 1
        let node: UInt32
        switch byte(row, col) {
        case Self.doubleQuote?:
            node = scalar(try readQuoted(), .doubleQuoted)
        case Self.singleQuote?:
            node = scalar(try readQuoted(), .singleQuoted)
        case Self.star?:
            node = try parseAlias()
            guard arena.kind(node) == .scalar else { throw error("the key of an alias must be a scalar") }
        default:
            try checkPlainStart(row, col)
            node = scalar(plainKey())
        }
        skipBlanks()
        guard byte(row, col) == Self.colon, isSeparator(byte(row, col + 1)) else {
            throw error("expected a colon after a key")
        }
        col += 1
        // Kotva na klíči se zaregistruje, tag `!!str` nemění text
        _ = applyProperties(props, to: node)
        return node
    }

    /// Plain klíč až po dvojtečku, bez koncových mezer.
    private mutating func plainKey() -> String {
        let start = col
        while let ch = byte(row, col), !(ch == Self.colon && isSeparator(byte(row, col + 1))) {
            col += 1
        }
        var end = col
        while end > start && isWhitespace(byte(row, end - 1)) { end -= 1 }
        return slice(row, start, end)
    }

    /// Hodnota za dvojtečkou. Prázdná hodnota je plain `""` (null).
    mutating func parseMappingValue(parent mapIndent: Int) throws -> UInt32 {
        skipBlanks()
        if restIsBlank(row, col) {
            col = lineLength(row)
            return try parseBlockValue(parent: mapIndent, sequenceAtSameIndent: true)
        }
        return try parseNode(parent: mapIndent, inline: false)
    }

    /// Hodnota na dalších řádcích, když za klíčem nebo pomlčkou nic není.
    /// Pokud se nic nečte, kurzor zůstává na konci aktuálního řádku.
    mutating func parseBlockValue(parent parentIndent: Int, sequenceAtSameIndent: Bool) throws -> UInt32 {
        guard let next = try nextContent(after: row) else { return scalar("") }
        if next.indent > parentIndent {
            move(to: next.row, indent: next.indent)
            return try parseNode(parent: parentIndent, inline: true)
        }
        if sequenceAtSameIndent && next.indent == parentIndent && isSequenceEntry(next.row, next.indent) {
            move(to: next.row, indent: next.indent)
            return try parseSequence(indent: parentIndent)
        }
        return scalar("")
    }
}
