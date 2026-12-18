/// Chomping blokového skaláru: `-` bez konce řádku, výchozí jeden konec řádku, `+` všechny konce.
nonisolated enum YamlChomp: Sendable {
    case clip, strip, keep
}

nonisolated extension YamlReader {
    /// Blokový skalár `|` (literal) nebo `>` (folded). `parent` je odsazení rodiče.
    mutating func parseBlockScalar(parent parentIndent: Int) throws -> YamlTree {
        let literal = byte(row, col) == UInt8(ascii: "|")
        let (chomp, explicit) = try parseBlockHeader()

        let header = row
        var texts: [String] = []
        var bodyEnd = 0
        var lastRow = header
        var width = explicit.map { parentIndent < 0 ? $0 : parentIndent + $0 }
        var next = header + 1
        while next < lineCount, documentMarker(next) == nil {
            // Prázdný řádek. Řádek s mezerami nad odsazení obsahu je obsah (zbytek mezer se zachová)
            if isBlankLine(next) && (width.map { lineLength(next) <= $0 } ?? true) {
                texts.append("")
                next += 1
                continue
            }
            var indent = 0
            while byte(next, indent) == Self.space { indent += 1 }
            if width == nil && indent <= parentIndent { break }
            let current = width ?? indent
            if indent < current { break }
            width = current
            texts.append(slice(next, current, lineLength(next)))
            bodyEnd = texts.count
            lastRow = next
            next += 1
        }
        let trailing = texts.count - bodyEnd
        row = lastRow
        col = lineLength(lastRow)
        var text = Self.blockText(Array(texts.prefix(bodyEnd)), literal: literal, chomp: chomp, trailing: trailing)
        // Poslední řádek souboru bez konce řádku nemá zalomení, které by mu chomping přidal
        if trailing == 0 && lastRow == lineCount - 1 && !endsWithBreak && text.hasSuffix("\n") {
            text.removeLast()
        }
        return .scalar(text, literal ? .literal : .folded)
    }

    /// Indikátory za `|` nebo `>` v libovolném pořadí. Kurzor skončí na konci hlavičky.
    private mutating func parseBlockHeader() throws -> (chomp: YamlChomp, explicit: Int?) {
        col += 1
        var chomp = YamlChomp.clip
        var explicit: Int?
        for _ in 0..<2 {
            guard let ch = byte(row, col) else { break }
            if ch == Self.plus {
                chomp = .keep
            } else if ch == Self.dash {
                chomp = .strip
            } else if (0x31...0x39).contains(ch) {
                explicit = Int(ch - 0x30)
            } else {
                break
            }
            col += 1
        }
        guard restIsBlank(row, col) else { throw error("neplatná hlavička blokového skaláru") }
        col = lineLength(row)
        return (chomp, explicit)
    }

    /// Text bloku z řádků obsahu. `trailing` je počet prázdných řádků za obsahem.
    static func blockText(_ body: [String], literal: Bool, chomp: YamlChomp, trailing: Int) -> String {
        guard !body.isEmpty else {
            return chomp == .keep ? String(repeating: "\n", count: trailing) : ""
        }
        var text = literal ? body.joined(separator: "\n") : foldBlock(body)
        if chomp != .strip { text += "\n" }
        if chomp == .keep { text += String(repeating: "\n", count: trailing) }
        return text
    }

    /// Složení řádků folded skaláru. Mezi dvěma běžnými řádky je zalomení mezera,
    /// odsazený řádek (začíná mezerou nebo tabem) zalomení zachová.
    static func foldBlock(_ lines: [String]) -> String {
        var text = ""
        var blanks = 0
        var previousNormal: Bool?
        for line in lines {
            if line.isEmpty {
                blanks += 1
                continue
            }
            let more = line.hasPrefix(" ") || line.hasPrefix("\t")
            let separator: String
            if let normal = previousNormal {
                if normal && !more {
                    separator = blanks == 0 ? " " : String(repeating: "\n", count: blanks)
                } else {
                    separator = "\n" + String(repeating: "\n", count: blanks)
                }
            } else {
                separator = String(repeating: "\n", count: blanks)
            }
            text += separator + line
            previousNormal = !more
            blanks = 0
        }
        return text
    }
}
