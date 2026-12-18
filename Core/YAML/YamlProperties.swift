/// Kotvená hodnota: strom, cena rozvinutí v uzlech a výška podstromu.
nonisolated struct YamlAnchor: Sendable {
    let tree: YamlTree
    let cost: Int
    let height: Int
}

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
    /// `height` je výška podstromu hodnoty, alias ji převezme do hloubky.
    mutating func applyProperties(_ props: YamlProperties, to value: YamlTree, height: Int = 0) -> YamlTree {
        var result = value
        if Self.strTags.contains(props.tag ?? ""), case .scalar(let text, .plain) = value {
            result = .scalar(text, .singleQuoted)
        }
        if let anchor = props.anchor {
            anchors[anchor] = YamlAnchor(tree: result, cost: work - props.mark, height: height)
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
        guard let anchor = anchors[name] else {
            throw error("neexistující alias \(name)", col: start)
        }
        // Podstrom aliasu nesmí překročit hloubku, jinak by se při uvolnění stromu mohl přetéct zásobník
        let top = depth + anchor.height
        guard top <= Self.maxDepth else {
            throw error("alias překračuje hloubku \(Self.maxDepth)", col: start)
        }
        peak = max(peak, top)
        work += anchor.cost
        guard work <= workLimit else {
            throw error("rozvinutí aliasů překročilo limit \(workLimit) uzlů", col: start)
        }
        return anchor.tree
    }
}
