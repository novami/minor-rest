/// Parser YAML bez externích knihoven. Podporuje blokové a flow mapy a sekvence, skaláry, bloková data,
/// kotvy, aliasy, explicitní `? klíč` a složené klíče. Tagy se ignorují, `!!str` jen zachová řetězec.
/// Klíč `<<` je obyčejný klíč, merge se neprovádí (stejně jako Yams.compose).
nonisolated enum YamlParser {
    /// Strom prvního dokumentu. Prázdný dokument vrací nil.
    static func parse(_ text: String) throws -> YamlTree? {
        // Kopie vstupu nevzniká, pokud je text nativní UTF-8 řetězec
        var copy = text
        return try copy.withUTF8 { raw in
            let reader = try makeReader(raw)
            guard reader.hasCR else { return try read(reader) }
            // CR se odstraní v kopii vstupu, až potom se čte
            let owned = YamlReader.normalizedLineBreaks(reader.bytes)
            return try owned.withUnsafeBufferPointer { try read(makeReader($0)) }
        }
    }

    /// Čtení bez BOM. Úvodní BOM se přeskočí posunutím začátku, bajty se nekopírují.
    private static func makeReader(_ raw: UnsafeBufferPointer<UInt8>) throws -> YamlReader {
        guard raw.count < Int(UInt32.max) - 1 else { throw CoreError(.yamlInvalid, "document is too large") }
        var bytes = raw
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes = UnsafeBufferPointer(rebasing: bytes.dropFirst(3)) }
        return YamlReader(bytes: bytes)
    }

    private static func read(_ reader: YamlReader) throws -> YamlTree? {
        var reader = reader
        try reader.checkCharacters()
        guard let root = try reader.parseDocument() else { return nil }
        return YamlTree(storage: YamlStorage(reader.arena), index: root)
    }
}

nonisolated extension YamlReader {
    /// Volitelná hlavička `---`, kořen a volitelný konec `...`. Další dokumenty se nečtou.
    mutating func parseDocument() throws -> UInt32? {
        // Direktivy `%...` (například `%YAML 1.2`) se přeskočí, musí je ale následovat `---`
        var after = -1
        while let next = try nextContent(after: after), byte(next.row, 0) == Self.percent {
            let name = directiveName(next.row)
            guard name == "YAML" || name == "TAG" else {
                throw error("unknown directive \"\(name)\"", row: next.row, col: 0)
            }
            after = next.row
        }
        guard var start = try nextContent(after: after) else {
            if after >= 0 { throw error("a directive must be followed by the marker ---", row: after, col: 0) }
            return nil
        }
        if after >= 0 && documentMarker(start.row) != Self.dash {
            throw error("a directive must be followed by the marker ---", row: start.row, col: 0)
        }
        if documentMarker(start.row) == Self.dash {
            move(to: start.row, indent: 3)
            skipBlanks()
            if !restIsBlank(row, col) { return try parseRoot() }
            guard let next = try nextContent(after: start.row) else { return nil }
            start = next
        }
        let marker = documentMarker(start.row)
        if marker == Self.dot {
            try checkNoMoreDocuments(after: start.row, skipEndMarkers: false)
            return nil
        }
        if marker == Self.dash { throw error("more than one document is not supported", row: start.row, col: 0) }
        move(to: start.row, indent: start.indent)
        return try parseRoot()
    }

    /// Název direktivy bez `%`, například `YAML` z `%YAML 1.2`.
    private func directiveName(_ rowIndex: Int) -> String {
        var end = 1
        while !isSeparator(byte(rowIndex, end)) { end += 1 }
        return slice(rowIndex, 1, end)
    }

    private mutating func parseRoot() throws -> UInt32 {
        let root = try parseNode(parent: -1, inline: true)
        try finishDocument()
        return root
    }

    /// Za kořenem smí být jen komentář, prázdné řádky nebo konec dokumentu `...`.
    private func finishDocument() throws {
        guard let next = try nextContent(after: row) else { return }
        let marker = documentMarker(next.row)
        if marker == Self.dot {
            try checkNoMoreDocuments(after: next.row, skipEndMarkers: true)
            return
        }
        if marker == Self.dash { throw error("more than one document is not supported", row: next.row, col: 0) }
        throw error("unexpected content", row: next.row, col: next.indent)
    }

    /// Za značkou `...` nesmí být obsah. Další dokumenty se nepodporují a nesmějí tiše zmizet.
    /// Opakované `...` za obsahem se přeskočí, jinak ho Yams také přijímá.
    private func checkNoMoreDocuments(after rowIndex: Int, skipEndMarkers: Bool) throws {
        var from = rowIndex
        while let next = try nextContent(after: from) {
            guard skipEndMarkers && documentMarker(next.row) == Self.dot else {
                throw error("more than one document is not supported", row: next.row, col: 0)
            }
            from = next.row
        }
    }
}
