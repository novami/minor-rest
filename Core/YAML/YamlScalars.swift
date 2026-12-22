import Foundation

/// Stav uvozovkového skaláru: výstupní bajty, konec obsahu pro ořez mezer na konci řádku
/// a příznak escapovaného zalomení řádku.
nonisolated struct YamlQuoted {
    static let simpleEscapes: [UInt8: UInt8] = [
        UInt8(ascii: "0"): 0x00, UInt8(ascii: "a"): 0x07, UInt8(ascii: "b"): 0x08,
        UInt8(ascii: "\t"): 0x09, UInt8(ascii: "t"): 0x09, UInt8(ascii: "n"): 0x0A,
        UInt8(ascii: "v"): 0x0B, UInt8(ascii: "f"): 0x0C, UInt8(ascii: "r"): 0x0D,
        UInt8(ascii: "e"): 0x1B, UInt8(ascii: " "): 0x20, UInt8(ascii: "\""): 0x22,
        UInt8(ascii: "/"): 0x2F, UInt8(ascii: "\\"): 0x5C
    ]
    static let namedEscapes: [UInt8: UInt32] = [
        UInt8(ascii: "N"): 0x85, UInt8(ascii: "_"): 0xA0,
        UInt8(ascii: "L"): 0x2028, UInt8(ascii: "P"): 0x2029
    ]
    static let hexEscapes: [UInt8: Int] = [UInt8(ascii: "x"): 2, UInt8(ascii: "u"): 4, UInt8(ascii: "U"): 8]

    var out: [UInt8] = []
    var mark = 0
    var escapedBreak = false

    /// Ořízne mezery na konci řádku, které nejsou součástí obsahu.
    mutating func trimLine() {
        out.removeSubrange(mark...)
    }

    static func hexValue(_ ch: UInt8) -> UInt32? {
        switch ch {
        case 0x30...0x39: UInt32(ch - 0x30)
        case 0x41...0x46: UInt32(ch - 0x41 + 10)
        case 0x61...0x66: UInt32(ch - 0x61 + 10)
        default: nil
        }
    }
}

nonisolated extension YamlReader {
    /// Plain skalár přes více řádků. Pokračovací řádek musí být odsazen hlouběji než `parent`.
    /// Zalomení se spojí mezerou, prázdné řádky se převedou na `\n`.
    mutating func parsePlain(parent parentIndent: Int) throws -> UInt32 {
        try checkPlainStart(row, col)
        var part = plainPart(row, from: col)
        var text = part.text
        var blanks = 0
        var next = row + 1
        while !part.comment, next < lineCount {
            if isBlankLine(next) {
                blanks += 1
                next += 1
                continue
            }
            guard let indent = try contentIndent(of: next), indent > parentIndent,
                  documentMarker(next) == nil else { break }
            if isMappingEntry(next, indent) {
                throw error("neočekávaný klíč uvnitř víceřádkového skaláru", row: next, col: indent)
            }
            part = plainPart(next, from: indent)
            text += blanks == 0 ? " " : String(repeating: "\n", count: blanks)
            text += part.text
            row = next
            blanks = 0
            next += 1
        }
        col = lineLength(row)
        return scalar(text)
    }

    /// Text řádku od `column` bez koncových mezer a komentáře. Příznak říká, že řádek končí komentářem.
    func plainPart(_ rowIndex: Int, from column: Int) -> (text: String, comment: Bool) {
        var i = column
        var comment = false
        while let ch = byte(rowIndex, i) {
            if ch == Self.hash && i > column && isWhitespace(byte(rowIndex, i - 1)) {
                comment = true
                break
            }
            i += 1
        }
        var end = i
        while end > column && isWhitespace(byte(rowIndex, end - 1)) { end -= 1 }
        return (slice(rowIndex, column, end), comment)
    }

    /// Čte uvozovkový skalár od kurzoru přes více řádků. Kurzor skončí za uzavírající uvozovkou.
    mutating func readQuoted() throws -> String {
        let quote = byte(row, col) ?? Self.singleQuote
        if let simple = readSimpleQuoted(quote) { return simple }
        let isDouble = quote == Self.doubleQuote
        col += 1
        var buf = YamlQuoted()
        while true {
            guard let ch = byte(row, col) else {
                try foldQuoted(&buf)
                continue
            }
            if ch == quote {
                if !isDouble && byte(row, col + 1) == quote {
                    buf.out.append(quote)
                    buf.mark = buf.out.count
                    col += 2
                    continue
                }
                col += 1
                return YamlReader.text(buf.out)
            }
            if isDouble && ch == Self.backslash {
                col += 1
                if byte(row, col) == nil {
                    buf.escapedBreak = true
                } else {
                    try appendEscape(&buf)
                }
                continue
            }
            buf.out.append(ch)
            if ch != Self.space && ch != Self.tab { buf.mark = buf.out.count }
            col += 1
        }
    }

    /// Uvozovkový skalár na jednom řádku bez escapů a bez `''` se přečte přímo z bajtů. Jinak nil.
    private mutating func readSimpleQuoted(_ quote: UInt8) -> String? {
        var i = col + 1
        while let ch = byte(row, i) {
            if ch == quote {
                if quote == Self.singleQuote && byte(row, i + 1) == quote { return nil }
                let text = slice(row, col + 1, i)
                col = i + 1
                return text
            }
            if ch == Self.backslash && quote == Self.doubleQuote { return nil }
            i += 1
        }
        return nil
    }

    /// Přechod na další řádek uvozovkového skaláru. Prázdné řádky dají `\n`, jinak mezera.
    private mutating func foldQuoted(_ buf: inout YamlQuoted) throws {
        if !buf.escapedBreak { buf.trimLine() }
        var next = row + 1
        var breaks = 0
        var indent = 0
        while true {
            guard next < lineCount else { throw error("neukončený uvozovkový skalár") }
            if documentMarker(next) != nil {
                throw error("značka dokumentu uvnitř uvozovkového skaláru", row: next, col: 0)
            }
            indent = 0
            while isWhitespace(byte(next, indent)) { indent += 1 }
            if byte(next, indent) != nil { break }
            breaks += 1
            next += 1
        }
        row = next
        col = indent
        if buf.escapedBreak {
            // Escapované zalomení se nesloučí, prázdné řádky za ním zůstanou jako `\n`
            buf.escapedBreak = false
            buf.out.append(contentsOf: repeatElement(Self.lf, count: breaks))
        } else if breaks == 0 {
            buf.out.append(Self.space)
        } else {
            buf.out.append(contentsOf: repeatElement(Self.lf, count: breaks))
        }
        buf.mark = buf.out.count
    }

    /// Escape sekvence za zpětným lomítkem. Kurzor je na znaku za lomítkem.
    private mutating func appendEscape(_ buf: inout YamlQuoted) throws {
        guard let ch = byte(row, col) else { throw error("neukončená escape sekvence") }
        col += 1
        if let value = YamlQuoted.simpleEscapes[ch] {
            buf.out.append(value)
        } else if let value = YamlQuoted.namedEscapes[ch] {
            try appendScalar(value, &buf)
        } else if let digits = YamlQuoted.hexEscapes[ch] {
            try appendScalar(joinSurrogates(try readHex(digits)), &buf)
        } else {
            throw error("neznámá escape sekvence")
        }
        buf.mark = buf.out.count
    }

    /// JSON zapisuje znaky mimo BMP dvojicí `\uD83D\uDE00`; osamocená polovina zůstane a skončí chybou.
    private mutating func joinSurrogates(_ high: UInt32) throws -> UInt32 {
        guard (0xD800..<0xDC00).contains(high), byte(row, col) == Self.backslash,
            byte(row, col + 1) == UInt8(ascii: "u")
        else { return high }
        col += 2
        let low = try readHex(4)
        guard (0xDC00..<0xE000).contains(low) else { return high }
        return 0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00)
    }

    private mutating func readHex(_ digits: Int) throws -> UInt32 {
        var value: UInt32 = 0
        for _ in 0..<digits {
            guard let ch = byte(row, col), let digit = YamlQuoted.hexValue(ch) else {
                throw error("neplatná hexadecimální escape sekvence")
            }
            value = value * 16 + digit
            col += 1
        }
        return value
    }

    private func appendScalar(_ value: UInt32, _ buf: inout YamlQuoted) throws {
        guard let scalar = Unicode.Scalar(value) else { throw error("neplatný znak Unicode") }
        buf.out.append(contentsOf: String(Character(scalar)).utf8)
    }
}
