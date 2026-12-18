/// Strom načteného YAML dokumentu. Pořadí klíčů mapy je zachované.
///
/// Název `YNode` už používá zápisová strana (`YAMLWriter.swift`), proto `YamlTree`.
nonisolated enum YamlTree: Sendable, Equatable {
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

    /// Text klíče mapy. Skalár je jeho text. Složený klíč (sekvence nebo mapa) se zapíše kompaktně
    /// ve flow stylu, bez uvozovek a s mezerou jen za čárkou a dvojtečkou: `[a, b]`, `{a: 1}`.
    /// Yams tu dává klíč `?`, zápis je záměrně čitelnější a dá se podle něj dohledat.
    var compactKey: String {
        switch self {
        case .scalar(let text, _): text
        case .sequence(let items): "[" + items.map(\.compactKey).joined(separator: ", ") + "]"
        case .mapping(let pairs): "{" + pairs.map { "\($0.key): \($0.value.compactKey)" }.joined(separator: ", ") + "}"
        }
    }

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
    /// Přijímá i slova yes/no/on/off (YAML 1.1) kvůli kompatibilitě se staršími soubory.
    var bool: Bool? {
        switch plainText?.lowercased() {
        case "true", "yes", "on": true
        case "false", "no", "off": false
        default: nil
        }
    }

    /// Celé číslo v desítkové, šestnáctkové (0x), osmičkové (0o nebo 0 na začátku), dvojkové (0b)
    /// nebo sexagesimální (`1:30` = 90) soustavě. Podtržítka se ignorují.
    var int: Int? {
        guard let text = plainText?.filter({ $0 != "_" }) else { return nil }
        if text == "0" || text == "+0" || text == "-0" { return 0 }

        var body = Substring(text)
        var sign = ""
        if body.hasPrefix("-") || body.hasPrefix("+") {
            sign = body.hasPrefix("-") ? "-" : ""
            body = body.dropFirst()
        }
        if body.first == "-" || body.first == "+" { return nil }
        if body.contains(":") {
            return Self.sexagesimalInt(body).map { sign == "-" ? 0 - $0 : $0 }
        }
        for (prefix, radix) in [("0x", 16), ("0b", 2), ("0o", 8), ("0", 8)] where body.hasPrefix(prefix) {
            return Int(sign + body.dropFirst(prefix.count), radix: radix)
        }
        return Int(sign + body, radix: 10)
    }

    /// Desetinné číslo včetně `.inf`, `-.inf`, `.nan` a sexagesimálního zápisu (`1:30.5`). Podtržítka se ignorují.
    var float: Double? {
        guard let text = plainText else { return nil }
        switch text.lowercased() {
        case ".inf", "+.inf": return .infinity
        case "-.inf": return -.infinity
        case ".nan": return .nan
        default:
            let clean = text.filter { $0 != "_" }
            // Double(_:) přijímá i inf a nan, které YAML jako číslo nebere
            guard let first = clean.first(where: { $0 != "+" && $0 != "-" }), first.isNumber || first == "." else {
                return nil
            }
            guard clean.contains(":") else { return Double(clean) }
            var body = Substring(clean)
            var sign = 1.0
            if body.hasPrefix("-") || body.hasPrefix("+") {
                sign = body.hasPrefix("-") ? -1 : 1
                body = body.dropFirst()
            }
            return Self.sexagesimal(body).map { sign * $0 }
        }
    }

    /// Hodnota `a:b:c` jako `(a * 60 + b) * 60 + c`. Každá část musí být nezáporné číslo.
    private static func sexagesimalInt(_ body: Substring) -> Int? {
        var total = 0
        for part in body.split(separator: ":", omittingEmptySubsequences: false) {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }), let digit = Int(part) else {
                return nil
            }
            let (scaled, overflow) = total.multipliedReportingOverflow(by: 60)
            let (sum, addOverflow) = scaled.addingReportingOverflow(digit)
            guard !overflow && !addOverflow else { return nil }
            total = sum
        }
        return total
    }

    /// Stejné jako `sexagesimalInt`, jen s desetinnými částmi (poslední část smí být `30.5`).
    private static func sexagesimal(_ body: Substring) -> Double? {
        var total = 0.0
        for part in body.split(separator: ":", omittingEmptySubsequences: false) {
            guard let digit = Double(part), digit >= 0 else { return nil }
            total = total * 60 + digit
        }
        return total
    }

    private var plainText: String? {
        guard let scalar, scalar.style == .plain else { return nil }
        return scalar.value
    }
}
