nonisolated struct YamlProperties: Sendable, Equatable {
    var anchor: String?
    var tag: String?
    /// Hodnota `work` před kotvou, podle rozdílu se počítá cena rozvinutí kotvy.
    var mark = 0
}

nonisolated extension YamlReader {
    static let strTags: Set<String> = ["!!str", "!<tag:yaml.org,2002:str>"]

    /// Kotvy `&name` a tagy `!...` před uzlem. Kurzor skončí na prvním znaku za mezerami.
    mutating func readProperties() throws -> YamlProperties {
        var props = YamlProperties(mark: work)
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
            anchorCost[anchor] = work - props.mark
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
        work += anchorCost[name] ?? 0
        guard work <= workLimit else {
            throw error("rozvinutí aliasů překročilo limit \(workLimit) uzlů", col: start)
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
        var seen = Set(explicit.map(\.key))
        var kept: [YPair] = []
        for pair in merged.reversed() where seen.insert(pair.key).inserted {
            kept.append(pair)
        }
        return kept.reversed() + explicit
    }
}
