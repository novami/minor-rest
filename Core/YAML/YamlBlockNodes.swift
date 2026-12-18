nonisolated extension YamlReader {
    /// Uzel začínající na kurzoru. `parent` je odsazení rodiče.
    /// `inline` povoluje mapu nebo sekvenci na stejném řádku jako `- ` nebo klíč rodiče.
    /// `inline` false znamená hodnotu klíče mapy, u které smí sekvence začínat na stejném odsazení.
    mutating func parseNode(parent parentIndent: Int, inline: Bool) throws -> YamlTree {
        try enterNode()
        defer { depth -= 1 }
        work += 1
        guard let first = byte(row, col) else { return .scalar("", .plain) }
        try rejectComplexKey()
        switch first {
        case Self.amp, Self.bang:
            return try parseProperties(parent: parentIndent, inline: inline)
        case Self.openSquare, Self.openCurly:
            let tree = try parseFlow()
            return try finishInline(tree)
        case Self.star where !isMappingEntry(row, col):
            let tree = try parseAlias()
            return try finishInline(tree)
        case UInt8(ascii: "|"), UInt8(ascii: ">"):
            return try parseBlockScalar(parent: parentIndent)
        default:
            break
        }
        if isSequenceEntry(row, col) {
            guard inline else { throw error("zanořená sekvence musí začínat na novém řádku") }
            return try parseSequence(indent: col)
        }
        if isMappingEntry(row, col) {
            guard inline else { throw error("zanořená mapa musí začínat na novém řádku") }
            return try parseMapping(indent: col)
        }
        return try parseScalar(parent: parentIndent)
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
        let value: YamlTree
        if restIsBlank(row, col) {
            col = lineLength(row)
            value = try parseBlockValue(parent: parentIndent, sequenceAtSameIndent: !inline)
        } else {
            value = try parseNode(parent: parentIndent, inline: inline)
        }
        return applyProperties(props, to: value)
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

    /// Bloková mapa s klíči na sloupci `mapIndent`. Duplicitní klíče zůstávají obě.
    /// Hodnoty `<<` se přidají do mapy, explicitní klíče mají přednost.
    mutating func parseMapping(indent mapIndent: Int) throws -> YamlTree {
        var explicit: [YPair] = []
        var merged: [YPair] = []
        while true {
            try rejectComplexKey()
            let (key, style) = try parseKey()
            let value = try parseMappingValue(parent: mapIndent)
            if style == .plain && key == "<<" {
                merged += Self.mergePairs(value)
            } else {
                explicit.append(YPair(key: key, value: value))
            }
            guard let next = try nextContent(after: row), documentMarker(next.row) == nil else { break }
            if next.indent > mapIndent {
                throw error("neočekávané odsazení", row: next.row, col: next.indent)
            }
            if next.indent < mapIndent || isSequenceEntry(next.row, next.indent) { break }
            move(to: next.row, indent: next.indent)
        }
        return .mapping(Self.mergeKeys(merged, explicit: explicit))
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

    /// Explicitní klíč `? ` se nepodporuje, jinak by se přečetl jako plain skalár.
    func rejectComplexKey() throws {
        if byte(row, col) == UInt8(ascii: "?") && isSeparator(byte(row, col + 1)) {
            throw error("explicitní klíč (?) není podporován")
        }
    }

    /// Klíč mapy včetně dvojtečky. Kurzor skončí za dvojtečkou. Vrací text klíče a jeho styl.
    mutating func parseKey() throws -> (key: String, style: ScalarStyle) {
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
            key = plainKey()
        }
        skipBlanks()
        guard byte(row, col) == Self.colon, isSeparator(byte(row, col + 1)) else {
            throw error("očekávána dvojtečka za klíčem")
        }
        col += 1
        let tree = applyProperties(props, to: .scalar(key, style))
        return (key, tree.scalar?.style ?? style)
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
