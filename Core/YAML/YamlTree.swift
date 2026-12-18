/// Strom načteného YAML dokumentu. Pořadí klíčů mapy je zachované.
///
/// Název `YNode` už používá zápisová strana (`YAMLWriter.swift`), proto `YamlTree`.
nonisolated indirect enum YamlTree: Sendable, Equatable {
    case scalar(String, ScalarStyle)
    case sequence([YamlTree])
    case mapping([YPair])
}

nonisolated enum ScalarStyle: Sendable, Equatable {
    case plain, singleQuoted, doubleQuoted, literal, folded
}

nonisolated struct YPair: Sendable, Equatable {
    let key: String
    let value: YamlTree
}

nonisolated extension YamlTree {
    /// Hodnota a styl skaláru.
    var scalar: (value: String, style: ScalarStyle)? {
        guard case .scalar(let value, let style) = self else { return nil }
        return (value, style)
    }

    var sequence: [YamlTree]? {
        guard case .sequence(let items) = self else { return nil }
        return items
    }

    var mapping: [YPair]? {
        guard case .mapping(let pairs) = self else { return nil }
        return pairs
    }

    /// Text skaláru v libovolném stylu.
    var string: String? { scalar?.value }

    /// Hodnota prvního klíče v mapě.
    subscript(key: String) -> YamlTree? {
        mapping?.first { $0.key == key }?.value
    }

    /// Prázdný nebo `~`/`null` skalár bez uvozovek.
    var isNull: Bool {
        guard let text = plainText else { return false }
        return ["", "~", "null", "Null", "NULL"].contains(text)
    }

    /// Převod pouze pro plain skaláry. Uvozované a blokové hodnoty zůstávají řetězce.
    /// Yams přijímá i slova yes/no/on/off (YAML 1.1), držíme se jeho chování.
    var bool: Bool? {
        switch plainText?.lowercased() {
        case "true", "yes", "on": true
        case "false", "no", "off": false
        default: nil
        }
    }

    /// Celé číslo v desítkové, šestnáctkové (0x), osmičkové (0o nebo 0 na začátku) a dvojkové (0b) soustavě.
    /// Podtržítka se ignorují. Sexagesimální zápis (`1:30`) zatím není podporován.
    var int: Int? {
        guard let text = plainText?.filter({ $0 != "_" }) else { return nil }
        if text == "0" || text == "+0" || text == "-0" { return 0 }

        var body = Substring(text)
        var sign = ""
        if body.hasPrefix("-") || body.hasPrefix("+") {
            sign = body.hasPrefix("-") ? "-" : ""
            body = body.dropFirst()
        }
        for (prefix, radix) in [("0x", 16), ("0b", 2), ("0o", 8), ("0", 8)] where body.hasPrefix(prefix) {
            return Int(sign + body.dropFirst(prefix.count), radix: radix)
        }
        return Int(sign + body, radix: 10)
    }

    /// Desetinné číslo včetně `.inf`, `-.inf` a `.nan`. Podtržítka se ignorují.
    /// Sexagesimální zápis zatím není podporován.
    var float: Double? {
        guard let text = plainText else { return nil }
        switch text.lowercased() {
        case ".inf", "+.inf": return .infinity
        case "-.inf": return -.infinity
        case ".nan": return .nan
        default: return Double(text.filter { $0 != "_" })
        }
    }

    private var plainText: String? {
        guard let scalar, scalar.style == .plain else { return nil }
        return scalar.value
    }
}
