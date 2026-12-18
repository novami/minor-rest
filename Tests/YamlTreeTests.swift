import Testing

@testable import MinorREST

struct YamlTreeTests {
    @Test(arguments: ["true", "True", "TRUE", "yes", "on"])
    func truthyPlainScalars(text: String) {
        #expect(YamlTree.scalar(text, .plain).bool == true)
    }

    @Test(arguments: ["false", "No", "off"])
    func falsyPlainScalars(text: String) {
        #expect(YamlTree.scalar(text, .plain).bool == false)
    }

    @Test(arguments: [
        ("42", 42), ("-7", -7), ("+3", 3), ("1_000", 1000), ("0x1F", 31), ("0o17", 15),
        ("0b101", 5), ("017", 15), ("0", 0), ("-0", 0)
    ])
    func intsPlainScalars(text: String, expected: Int) {
        #expect(YamlTree.scalar(text, .plain).int == expected)
    }

    @Test(arguments: [("1e3", 1000.0), ("1.5", 1.5), ("0x1F", 31.0), ("1_0.5", 10.5)])
    func floatsPlainScalars(text: String, expected: Double) {
        #expect(YamlTree.scalar(text, .plain).float == expected)
    }

    @Test func specialFloatsAndNull() {
        #expect(YamlTree.scalar(".inf", .plain).float == .infinity)
        #expect(YamlTree.scalar("-.inf", .plain).float == -.infinity)
        #expect(YamlTree.scalar(".NaN", .plain).float?.isNaN == true)
        #expect(YamlTree.scalar("~", .plain).isNull)
        #expect(YamlTree.scalar("", .plain).isNull)
        #expect(!YamlTree.scalar("~", .doubleQuoted).isNull)
        #expect(!YamlTree.scalar("nil", .plain).isNull)
    }

    @Test(arguments: ["'true'", "\"42\"", "\"~\"", "|"])
    func quotedScalarsStayStrings(text: String) {
        let quoted = YamlTree.scalar(text, .singleQuoted)
        #expect(quoted.bool == nil)
        #expect(quoted.int == nil)
        #expect(quoted.float == nil)
        #expect(quoted.isNull == false)
        #expect(quoted.string == text)
    }

    @Test func invalidPlainScalarsAreNotNumbers() {
        #expect(YamlTree.scalar("08", .plain).int == nil)
        #expect(YamlTree.scalar("1.5", .plain).int == nil)
        #expect(YamlTree.scalar("", .plain).int == nil)
        #expect(YamlTree.scalar("abc", .plain).float == nil)
    }

    @Test func mappingKeepsOrderAndFindsFirstKey() {
        let node = YamlTree.mapping([
            YPair(key: "b", value: .scalar("2", .plain)),
            YPair(key: "a", value: .scalar("1", .plain)),
            YPair(key: "b", value: .scalar("3", .plain))
        ])
        #expect(node.mapping?.map(\.key) == ["b", "a", "b"])
        #expect(node["b"]?.int == 2)
        #expect(node["missing"] == nil)
        #expect(YamlTree.sequence([]).sequence?.isEmpty == true)
    }
}

/// Stavba stromů pro testy. Každý strom dostane vlastní úložiště, podstromy se zkopírují.
extension YamlTree {
    static func scalar(_ text: String, _ style: ScalarStyle) -> YamlTree {
        var arena = YamlArena()
        let index = arena.addScalar(text, style)
        return YamlTree(storage: YamlStorage(arena), index: index)
    }

    static func sequence(_ items: [YamlTree]) -> YamlTree {
        build(.sequence) { arena in
            items.map { copy($0, into: &arena) }
        }
    }

    static func mapping(_ pairs: [YPair]) -> YamlTree {
        build(.mapping) { arena in
            pairs.flatMap { pair in
                [arena.addScalar(pair.key, .plain), copy(pair.value, into: &arena)]
            }
        }
    }

    private static func build(_ kind: Kind, _ children: (inout YamlArena) -> [UInt32]) -> YamlTree {
        var arena = YamlArena()
        let indices = children(&arena)
        let index = arena.addCollection(kind, indices[...])
        return YamlTree(storage: YamlStorage(arena), index: index)
    }

    private static func copy(_ tree: YamlTree, into arena: inout YamlArena) -> UInt32 {
        let source = tree.storage.arena
        switch tree.kind {
        case .scalar:
            return arena.addScalar(source.text(tree.index), source.style(tree.index))
        case .sequence:
            let items = source.children(tree.index).map {
                copy(YamlTree(storage: tree.storage, index: $0), into: &arena)
            }
            return arena.addCollection(.sequence, items[...])
        case .mapping:
            let flat = source.children(tree.index)
            var items: [UInt32] = []
            for position in stride(from: flat.startIndex, to: flat.endIndex, by: 2) {
                items.append(arena.addScalar(source.text(flat[position]), .plain))
                items.append(copy(YamlTree(storage: tree.storage, index: flat[position + 1]), into: &arena))
            }
            return arena.addCollection(.mapping, items[...])
        }
    }
}
