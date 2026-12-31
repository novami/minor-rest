/// Kotvená hodnota: uzel v úložišti, cena rozvinutí v uzlech a výška podstromu.
nonisolated struct YamlAnchor: Sendable {
    let node: UInt32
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
                guard !name.isEmpty else { throw error("empty name of an anchor", col: start) }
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
    mutating func applyProperties(_ props: YamlProperties, to value: UInt32, height: Int = 0) -> UInt32 {
        var result = value
        let node = arena.nodes[Int(value)]
        if Self.strTags.contains(props.tag ?? ""), node.kind == .scalar, node.style == .plain {
            // Nový uzel sdílí text v poolu, bajty se nekopírují
            result = arena.addNode(YamlNode(kind: .scalar, style: .singleQuoted, start: node.start, count: node.count))
        }
        if let anchor = props.anchor {
            anchors[anchor] = YamlAnchor(node: result, cost: work - props.mark, height: height)
        }
        return result
    }

    /// Alias `*name` se rozvine do kopie kotvené hodnoty. Kurzor je na `*`, skončí za názvem.
    mutating func parseAlias() throws -> UInt32 {
        let start = col
        col += 1
        let nameStart = col
        while let ch = byte(row, col), !isSeparator(ch), !isFlowIndicator(ch) {
            col += 1
        }
        let name = slice(row, nameStart, col)
        guard let anchor = anchors[name] else {
            throw error("unknown alias \"\(name)\"", col: start)
        }
        // Podstrom aliasu nesmí překročit hloubku, jinak by se při uvolnění stromu mohl přetéct zásobník
        let top = depth + anchor.height
        guard top <= Self.maxDepth else {
            throw error("an alias exceeds the depth of \(Self.maxDepth)", col: start)
        }
        peak = max(peak, top)
        work += anchor.cost
        guard work <= workLimit else {
            throw error("aliases expand to more than \(workLimit) nodes", col: start)
        }
        return anchor.node
    }
}
