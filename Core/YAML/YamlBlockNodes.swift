/// Složený klíč (`[a, b]` nebo `{a: 1}`) přečtený před dvojtečkou, s pozicí začátku.
nonisolated struct YamlFlowKey {
    let tree: YamlTree
    let row: Int
    let col: Int
}

nonisolated extension YamlReader {
    /// Uzel začínající na kurzoru. `parent` je odsazení rodiče.
    /// `inline` povoluje mapu nebo sekvenci na stejném řádku jako `- ` nebo klíč rodiče.
    /// `inline` false znamená hodnotu klíče mapy, u které smí sekvence začínat na stejném odsazení.
    mutating func parseNode(parent parentIndent: Int, inline: Bool) throws -> YamlTree {
        try enterNode()
        defer { depth -= 1 }
        work += 1
        guard let first = byte(row, col) else { return .scalar("", .plain) }
        switch first {
        case Self.amp, Self.bang:
            return try parseProperties(parent: parentIndent, inline: inline)
        case Self.openSquare, Self.openCurly:
            return try parseFlowStart(inline: inline)
        case Self.star where !isMappingEntry(row, col):
            let tree = try parseAlias()
            return try finishInline(tree)
        case UInt8(ascii: "|"), UInt8(ascii: ">"):
            return try parseBlockScalar(parent: parentIndent)
        default:
            return try parseBlockNode(parent: parentIndent, inline: inline)
        }
    }

    /// Uzel bez kotvy, tagu a flow kolekce: sekvence, mapa nebo skalár. Pořadí je důležité,
    /// `- a: b` je sekvence a `? a` je explicitní klíč.
    mutating func parseBlockNode(parent parentIndent: Int, inline: Bool) throws -> YamlTree {
        if isSequenceEntry(row, col) {
            guard inline else { throw error("zanořená sekvence musí začínat na novém řádku") }
            return try parseSequence(indent: col)
        }
        if isExplicitKey(row, col) || isMappingEntry(row, col) {
            guard inline else { throw error("zanořená mapa musí začínat na novém řádku") }
            return try parseMapping(indent: col)
        }
        return try parseScalar(parent: parentIndent)
    }

    /// Flow kolekce na začátku uzlu. Pokud za ní následuje `:`, je to mapa se složeným klíčem `[a, b]: c`.
    mutating func parseFlowStart(inline: Bool) throws -> YamlTree {
        let start = col
        let startRow = row
        let tree = try parseFlow()
        guard isFlowKeyColon() else { return try finishInline(tree) }
        guard inline else { throw error("zanořená mapa musí začínat na novém řádku") }
        return try parseMapping(indent: start, flowKey: YamlFlowKey(tree: tree, row: startRow, col: start))
    }

    /// Za hodnotou na řádku smí být jen mezery nebo komentář. Kurzor skončí na konci řádku.
    mutating func finishInline(_ tree: YamlTree) throws -> YamlTree {
        guard restIsBlank(row, col) else { throw error("neočekávaný znak za hodnotou") }
        col = lineLength(row)
        return tree
    }

    /// Kotvy a tagy před hodnotou. Mapa na stejném řádku patří prvnímu klíči, proto se kurzor vrací na začátek.
    mutating func parseProperties(parent parentIndent: Int, inline: Bool) throws -> YamlTree {
        let start = col
        let props = try readProperties()
        let isFlow = byte(row, col) == Self.openSquare || byte(row, col) == Self.openCurly
        if !isFlow && isMappingEntry(row, col) {
            guard inline else { throw error("zanořená mapa musí začínat na novém řádku") }
            col = start
            return try parseMapping(indent: start)
        }
        let base = depth
        let outerPeak = peak
        peak = depth
        let value: YamlTree
        if restIsBlank(row, col) {
            col = lineLength(row)
            value = try parseBlockValue(parent: parentIndent, sequenceAtSameIndent: !inline)
        } else {
            value = try parseNode(parent: parentIndent, inline: inline)
        }
        let height = peak - base
        peak = max(outerPeak, peak)
        return applyProperties(props, to: value, height: height)
    }

    /// Uvozovkový nebo plain skalár. Za uvozovkami smí být jen komentář.
    mutating func parseScalar(parent parentIndent: Int) throws -> YamlTree {
        guard let first = byte(row, col) else { return .scalar("", .plain) }
        if first == Self.doubleQuote || first == Self.singleQuote {
            let style: ScalarStyle = first == Self.doubleQuote ? .doubleQuoted : .singleQuoted
            let text = try readQuoted()
            guard restIsBlank(row, col) else { throw error("neočekávaný znak za uvozovkami") }
            col = lineLength(row)
            return .scalar(text, style)
        }
        return try parsePlain(parent: parentIndent)
    }

    /// Bloková mapa s klíči na sloupci `mapIndent`. Duplicitní klíč je chyba.
    /// `flowKey` je už přečtený složený klíč, jehož dvojtečka čeká na kurzoru.
    /// Klíč `<<` je obyčejný klíč, merge se neprovádí.
    mutating func parseMapping(indent mapIndent: Int, flowKey: YamlFlowKey? = nil) throws -> YamlTree {
        var pairs: [YPair] = []
        var seen: Set<String>?
        var pending = flowKey
        while true {
            let keyRow = pending?.row ?? row
            let keyCol = pending?.col ?? col
            let pair: YPair
            if let flow = pending {
                pair = try parseFlowKeyEntry(flow.tree, parent: mapIndent)
                pending = nil
            } else {
                pair = try parseMappingEntry(parent: mapIndent)
            }
            try checkDuplicate(pair.key, in: pairs, seen: &seen, row: keyRow, col: keyCol)
            pairs.append(pair)
            guard let next = try nextContent(after: row), documentMarker(next.row) == nil else { break }
            if next.indent > mapIndent {
                throw error("neočekávané odsazení", row: next.row, col: next.indent)
            }
            if next.indent < mapIndent || isSequenceEntry(next.row, next.indent) { break }
            move(to: next.row, indent: next.indent)
        }
        return .mapping(pairs)
    }

    /// Kontrola duplicitního klíče mapy. Do osmi klíčů se hledá lineárně bez alokace,
    /// u větší mapy se `seen` postaví jednou a dál se do něj jen vkládá.
    func checkDuplicate(_ key: String, in pairs: [YPair], seen: inout Set<String>?, row: Int, col: Int) throws {
        let duplicate: Bool
        if seen == nil && pairs.count < Self.linearKeyLimit {
            duplicate = pairs.contains { $0.key == key }
        } else {
            if seen == nil { seen = Set(pairs.map(\.key)) }
            duplicate = seen?.insert(key).inserted == false
        }
        guard duplicate else { return }
        throw error("duplicitní klíč „\(key)“", row: row, col: col)
    }

    /// Jeden pár bloková mapy: explicitní `? klíč` nebo implicitní `klíč: hodnota`.
    mutating func parseMappingEntry(parent mapIndent: Int) throws -> YPair {
        if isExplicitKey(row, col) {
            col += 1
            skipBlanks()
            let key: YamlTree
            if restIsBlank(row, col) {
                col = lineLength(row)
                key = try parseBlockValue(parent: mapIndent, sequenceAtSameIndent: false)
            } else {
                key = try parseNode(parent: mapIndent, inline: true)
            }
            return YPair(key: key.compactKey, value: try parseExplicitValue(parent: mapIndent))
        }
        if byte(row, col) == Self.openSquare || byte(row, col) == Self.openCurly {
            return try parseFlowKeyEntry(try parseFlow(), parent: mapIndent)
        }
        let key = try parseKey()
        return YPair(key: key, value: try parseMappingValue(parent: mapIndent))
    }

    /// Hodnota za `? klíč`. Dvojtečka `:` smí být až na dalším řádku se stejným odsazením jako `?`.
    /// Bez dvojtečky je hodnota prázdná (null).
    mutating func parseExplicitValue(parent mapIndent: Int) throws -> YamlTree {
        guard let next = try nextContent(after: row), next.indent == mapIndent,
              documentMarker(next.row) == nil, byte(next.row, next.indent) == Self.colon,
              isSeparator(byte(next.row, next.indent + 1)) else {
            return .scalar("", .plain)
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
    mutating func parseFlowKeyEntry(_ key: YamlTree, parent mapIndent: Int) throws -> YPair {
        skipBlanks()
        guard isFlowKeyColon() else { throw error("očekávána dvojtečka za složeným klíčem") }
        col += 1
        return YPair(key: key.compactKey, value: try parseMappingValue(parent: mapIndent))
    }

    /// Za složeným klíčem na stejném řádku následuje `:` a mezera nebo konec řádku. Kurzor se nemění.
    func isFlowKeyColon() -> Bool {
        var i = col
        while isWhitespace(byte(row, i)) { i += 1 }
        return byte(row, i) == Self.colon && isSeparator(byte(row, i + 1))
    }

    /// Bloková sekvence s pomlčkami na sloupci `seqIndent`.
    mutating func parseSequence(indent seqIndent: Int) throws -> YamlTree {
        var items: [YamlTree] = []
        while true {
            col += 1
            skipBlanks()
            items.append(try parseEntry(parent: seqIndent))
            guard let next = try nextContent(after: row), documentMarker(next.row) == nil else { break }
            if next.indent > seqIndent {
                throw error("neočekávané odsazení", row: next.row, col: next.indent)
            }
            guard next.indent == seqIndent, isSequenceEntry(next.row, seqIndent) else { break }
            move(to: next.row, indent: seqIndent)
        }
        return .sequence(items)
    }

    /// Položka sekvence za `- ` (kurzor je na prvním znaku za mezerami).
    mutating func parseEntry(parent seqIndent: Int) throws -> YamlTree {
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

    /// Skalární klíč mapy včetně dvojtečky. Kurzor skončí za dvojtečkou. Vrací text klíče.
    mutating func parseKey() throws -> String {
        let props = try readProperties()
        work += 1
        var key = ""
        var style = ScalarStyle.plain
        switch byte(row, col) {
        case Self.doubleQuote?:
            key = try readQuoted()
            style = .doubleQuoted
        case Self.singleQuote?:
            key = try readQuoted()
            style = .singleQuoted
        case Self.star?:
            guard let scalar = try parseAlias().scalar else { throw error("klíč aliasu musí být skalár") }
            (key, style) = scalar
        default:
            try checkPlainStart(row, col)
            key = plainKey()
        }
        skipBlanks()
        guard byte(row, col) == Self.colon, isSeparator(byte(row, col + 1)) else {
            throw error("očekávána dvojtečka za klíčem")
        }
        col += 1
        // Kotva na klíči se zaregistruje, tag `!!str` nemění text
        _ = applyProperties(props, to: .scalar(key, style))
        return key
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
    mutating func parseMappingValue(parent mapIndent: Int) throws -> YamlTree {
        skipBlanks()
        if restIsBlank(row, col) {
            col = lineLength(row)
            return try parseBlockValue(parent: mapIndent, sequenceAtSameIndent: true)
        }
        return try parseNode(parent: mapIndent, inline: false)
    }

    /// Hodnota na dalších řádcích, když za klíčem nebo pomlčkou nic není.
    /// Pokud se nic nečte, kurzor zůstává na konci aktuálního řádku.
    mutating func parseBlockValue(parent parentIndent: Int, sequenceAtSameIndent: Bool) throws -> YamlTree {
        guard let next = try nextContent(after: row) else { return .scalar("", .plain) }
        if next.indent > parentIndent {
            move(to: next.row, indent: next.indent)
            return try parseNode(parent: parentIndent, inline: true)
        }
        if sequenceAtSameIndent && next.indent == parentIndent && isSequenceEntry(next.row, next.indent) {
            move(to: next.row, indent: next.indent)
            return try parseSequence(indent: parentIndent)
        }
        return .scalar("", .plain)
    }
}
