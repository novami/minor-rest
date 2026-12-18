nonisolated struct YamlProperties: Sendable, Equatable {
    var anchor: String?
    var tag: String?
}

nonisolated extension YamlReader {
    static let strTags: Set<String> = ["!!str", "!<tag:yaml.org,2002:str>"]

    /// Kotvy `&name` a tagy `!...` před uzlem. Kurzor skončí na prvním znaku za mezerami.
    mutating func readProperties() throws -> YamlProperties {
        var props = YamlProperties()
        while let ch = byte(row, col), ch == Self.amp || ch == Self.bang {
            let start = col
            col += 1
            let nameStart = col
            while let next = byte(row, col), !isSeparator(next), !isFlowIndicator(next) {
                col += 1
            }
            let name = slice(row, nameStart, col)
            if ch == Self.amp {
                guard !name.isEmpty else { throw error("prázdný název kotvy", col: start) }
                props.anchor = name
            } else {
                props.tag = slice(row, start, col)
            }
            skipBlanks()
        }
        return props
    }

    /// Uloží kotvu. Plain skalár s tagem `!!str` dostane uvozovkový styl, aby se nepřevedl na bool nebo číslo.
    mutating func applyProperties(_ props: YamlProperties, to value: YamlTree) -> YamlTree {
        var result = value
        if Self.strTags.contains(props.tag ?? ""), case .scalar(let text, .plain) = value {
            result = .scalar(text, .singleQuoted)
        }
        if let anchor = props.anchor {
            anchors[anchor] = result
        }
        return result
    }

    /// Alias `*name` se rozvine do kopie kotvené hodnoty. Kurzor je na `*`, skončí za názvem.
    mutating func parseAlias() throws -> YamlTree {
        let start = col
        col += 1
        let nameStart = col
        while let ch = byte(row, col), !isSeparator(ch), !isFlowIndicator(ch) {
            col += 1
        }
        let name = slice(row, nameStart, col)
        guard let tree = anchors[name] else {
            throw error("neexistující alias \(name)", col: start)
        }
        return tree
    }

    /// Pary přidané klíčem `<<`. Mapa se přidá celá, ze sekvence map se bere od posledního prvku.
    static func mergePairs(_ value: YamlTree) -> [YPair] {
        switch value {
        case .mapping(let pairs): pairs
        case .sequence(let items): items.reversed().flatMap { $0.mapping ?? [] }
        default: []
        }
    }

    /// Výsledné klíče mapy. Explicitní klíče mají přednost, z klíčů `<<` zůstává poslední výskyt.
    static func mergeKeys(_ merged: [YPair], explicit: [YPair]) -> [YPair] {
        guard !merged.isEmpty else { return explicit }
        let explicitKeys = Set(explicit.map(\.key))
        var kept: [YPair] = []
        for (index, pair) in merged.enumerated() where !explicitKeys.contains(pair.key) {
            if !merged[(index + 1)...].contains(where: { $0.key == pair.key }) {
                kept.append(pair)
            }
        }
        return kept + explicit
    }
}
