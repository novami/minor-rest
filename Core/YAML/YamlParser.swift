/// Parser YAML bez externích knihoven. Podporuje blokové a flow mapy a sekvence, skaláry, bloková data,
/// kotvy, aliasy, explicitní `? klíč` a složené klíče. Tagy se ignorují, `!!str` jen zachová řetězec.
/// Klíč `<<` je obyčejný klíč, merge se neprovádí (stejně jako Yams.compose).
nonisolated enum YamlParser {
    /// Strom prvního dokumentu. Prázdný dokument vrací nil.
    static func parse(_ text: String) throws -> YamlTree? {
        var reader = YamlReader(text: text)
        try reader.checkCharacters()
        return try reader.parseDocument()
    }
}

nonisolated extension YamlReader {
    /// Volitelná hlavička `---`, kořen a volitelný konec `...`. Další dokumenty se nečtou.
    mutating func parseDocument() throws -> YamlTree? {
        // Direktivy `%...` (například `%YAML 1.2`) se přeskočí, musí je ale následovat `---`
        var after = -1
        while let next = try nextContent(after: after), byte(next.row, 0) == Self.percent {
            let name = directiveName(next.row)
            guard name == "YAML" || name == "TAG" else {
                throw error("neznámá direktiva \(name)", row: next.row, col: 0)
            }
            after = next.row
        }
        guard var start = try nextContent(after: after) else {
            if after >= 0 { throw error("direktiva musí být následována značkou ---", row: after, col: 0) }
            return nil
        }
        if after >= 0 && documentMarker(start.row) != Self.dash {
            throw error("direktiva musí být následována značkou ---", row: start.row, col: 0)
        }
        if documentMarker(start.row) == Self.dash {
            move(to: start.row, indent: 3)
            skipBlanks()
            if !restIsBlank(row, col) { return try parseRoot() }
            guard let next = try nextContent(after: start.row) else { return nil }
            start = next
        }
        let marker = documentMarker(start.row)
        if marker == Self.dot { return nil }
        if marker == Self.dash { throw error("více dokumentů není podporováno", row: start.row, col: 0) }
        move(to: start.row, indent: start.indent)
        return try parseRoot()
    }

    /// Název direktivy bez `%`, například `YAML` z `%YAML 1.2`.
    private func directiveName(_ rowIndex: Int) -> String {
        var end = 1
        while !isSeparator(byte(rowIndex, end)) { end += 1 }
        return slice(rowIndex, 1, end)
    }

    private mutating func parseRoot() throws -> YamlTree {
        let tree = try parseNode(parent: -1, inline: true)
        try finishDocument()
        return tree
    }

    /// Za kořenem smí být jen komentář, prázdné řádky nebo konec dokumentu `...`.
    private func finishDocument() throws {
        guard let next = try nextContent(after: row) else { return }
        let marker = documentMarker(next.row)
        if marker == Self.dot { return }
        if marker == Self.dash { throw error("více dokumentů není podporováno", row: next.row, col: 0) }
        throw error("neočekávaný obsah", row: next.row, col: next.indent)
    }
}
