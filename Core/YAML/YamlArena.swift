import Foundation

/// Uzel plochého úložiště. `bits` nese druh (bity 0 až 1) a styl skaláru (bity 2 až 4).
/// Skalár má v `start` offset textu v `pool` a v `count` jeho délku v bajtech. Sekvence a mapa mají
/// v `start` začátek v `links` a v `count` počet položek, u mapy počet párů (každý pár jsou dva odkazy).
nonisolated struct YamlNode: Sendable {
    let bits: UInt8
    let start: UInt32
    let count: UInt32

    init(kind: YamlTree.Kind, style: ScalarStyle = .plain, start: UInt32, count: UInt32) {
        bits = kind.rawValue | style.rawValue << 2
        self.start = start
        self.count = count
    }

    var kind: YamlTree.Kind { YamlTree.Kind(rawValue: bits & 3) ?? .scalar }
    var style: ScalarStyle { ScalarStyle(rawValue: bits >> 2) ?? .plain }
}

/// Plochá úložná struktura stromu. Uzly jsou v jednom poli, odkazy na potomky v dalším a texty
/// skalárů za sebou v bajtovém poolu. Alias ukazuje na stejný uzel, podstrom se nekopíruje.
nonisolated struct YamlArena: Sendable {
    var nodes: [YamlNode] = []
    var links: [UInt32] = []
    var pool: [UInt8] = []

    mutating func addScalar(_ text: String, _ style: ScalarStyle) -> UInt32 {
        let offset = UInt32(pool.count)
        var bytes = text
        let length = bytes.withUTF8 { buffer -> Int in
            pool.append(contentsOf: buffer)
            return buffer.count
        }
        return addNode(YamlNode(kind: .scalar, style: style, start: offset, count: UInt32(length)))
    }

    /// Sekvence z potomků, mapa z dvojic klíč, hodnota.
    mutating func addCollection(_ kind: YamlTree.Kind, _ children: ArraySlice<UInt32>) -> UInt32 {
        let start = UInt32(links.count)
        links.append(contentsOf: children)
        let count = kind == .mapping ? children.count / 2 : children.count
        return addNode(YamlNode(kind: kind, start: start, count: UInt32(count)))
    }

    mutating func addNode(_ node: YamlNode) -> UInt32 {
        nodes.append(node)
        return UInt32(nodes.count - 1)
    }

    func kind(_ index: UInt32) -> YamlTree.Kind { nodes[Int(index)].kind }

    func style(_ index: UInt32) -> ScalarStyle { nodes[Int(index)].style }

    /// Text skaláru.
    func text(_ index: UInt32) -> String {
        YamlReader.text(pool[poolRange(nodes[Int(index)])])
    }

    /// Stejný text dvou skalárů bez materializace `String`. Shodné bajty jsou vždy shodný text.
    /// Liší-li se a oba jsou ASCII, nejsou shodné. Jinak se porovnají řetězce, protože Swift porovnává
    /// kanonickou ekvivalencí (například Kelvinovo K se rovná K).
    func sameText(_ lhs: UInt32, _ rhs: UInt32) -> Bool {
        let left = poolRange(nodes[Int(lhs)])
        let right = poolRange(nodes[Int(rhs)])
        let sameBytes = pool.withUnsafeBufferPointer { buffer -> Bool in
            let leftBytes = UnsafeBufferPointer(rebasing: buffer[left])
            let rightBytes = UnsafeBufferPointer(rebasing: buffer[right])
            guard leftBytes.count == rightBytes.count else { return false }
            guard let leftStart = leftBytes.baseAddress, let rightStart = rightBytes.baseAddress else { return true }
            return memcmp(leftStart, rightStart, leftBytes.count) == 0
        }
        if sameBytes { return true }
        let bothASCII = pool.withUnsafeBufferPointer { buffer -> Bool in
            buffer[left].allSatisfy { $0 < 0x80 } && buffer[right].allSatisfy { $0 < 0x80 }
        }
        if bothASCII { return false }
        return text(lhs) == text(rhs)
    }

    /// Potomci sekvence, u mapy střídavě klíč a hodnota. Pro skalár je prázdný.
    func children(_ index: UInt32) -> ArraySlice<UInt32> {
        let node = nodes[Int(index)]
        guard node.kind != .scalar else { return [] }
        let length = node.kind == .mapping ? Int(node.count) * 2 : Int(node.count)
        return links[Int(node.start)..<Int(node.start) + length]
    }

    /// Text složeného klíče, viz `YamlTree.compactKey`.
    func compactKey(_ index: UInt32) -> String {
        switch kind(index) {
        case .scalar:
            return text(index)
        case .sequence:
            return "[" + children(index).map(compactKey).joined(separator: ", ") + "]"
        case .mapping:
            let flat = children(index)
            let pairs = stride(from: flat.startIndex, to: flat.endIndex, by: 2).map { position in
                "\(text(flat[position])): \(compactKey(flat[position + 1]))"
            }
            return "{" + pairs.joined(separator: ", ") + "}"
        }
    }

    /// Strukturální rovnost podstromů. Klíče se porovnávají podle textu, stejně jako `YPair`.
    static func equal(_ leftArena: YamlArena, _ lhs: UInt32, _ rightArena: YamlArena, _ rhs: UInt32) -> Bool {
        let kind = leftArena.kind(lhs)
        guard kind == rightArena.kind(rhs) else { return false }
        if kind == .scalar {
            return leftArena.style(lhs) == rightArena.style(rhs) && leftArena.text(lhs) == rightArena.text(rhs)
        }
        let leftChildren = leftArena.children(lhs)
        let rightChildren = rightArena.children(rhs)
        guard leftChildren.count == rightChildren.count else { return false }
        for (offset, (leftChild, rightChild)) in zip(leftChildren, rightChildren).enumerated() {
            let same = kind == .mapping && offset % 2 == 0
                ? leftArena.text(leftChild) == rightArena.text(rightChild)
                : equal(leftArena, leftChild, rightArena, rightChild)
            guard same else { return false }
        }
        return true
    }

    private func poolRange(_ node: YamlNode) -> Range<Int> {
        Int(node.start)..<Int(node.start + node.count)
    }
}

/// Neměnné úložiště sdílené všemi odkazy `YamlTree` z jednoho dokumentu. Drží se, dokud žije odkaz.
nonisolated final class YamlStorage: Sendable {
    let arena: YamlArena

    init(_ arena: YamlArena) {
        self.arena = arena
    }
}
