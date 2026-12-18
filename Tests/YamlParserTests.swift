import Foundation
import Testing
import Yams

@testable import MinorREST

struct YamlParserTests {
    @Test func nestedMappingWithSequences() throws {
        let text = """
        name: demo
        servers:
          - url: http://a
            tags:
              - x
              - y
          - url: http://b
        empty:
        last: "q"

        """
        let expected = YamlTree.mapping([
            YPair(key: "name", value: .scalar("demo", .plain)),
            YPair(key: "servers", value: .sequence([
                .mapping([
                    YPair(key: "url", value: .scalar("http://a", .plain)),
                    YPair(key: "tags", value: .sequence([.scalar("x", .plain), .scalar("y", .plain)]))
                ]),
                .mapping([YPair(key: "url", value: .scalar("http://b", .plain))])
            ])),
            YPair(key: "empty", value: .scalar("", .plain)),
            YPair(key: "last", value: .scalar("q", .doubleQuoted))
        ])
        #expect(try YamlParser.parse(text) == expected)
    }

    @Test func sequenceAtKeyIndentAndNestedCompactSequence() throws {
        let tree = try YamlParser.parse("key:\n- a\n- - x\n  - y\nnext: 1\n")
        #expect(tree == .mapping([
            YPair(key: "key", value: .sequence([
                .scalar("a", .plain),
                .sequence([.scalar("x", .plain), .scalar("y", .plain)])
            ])),
            YPair(key: "next", value: .scalar("1", .plain))
        ]))
    }

    @Test(arguments: [
        ("a: |\n  one\n  two\n", "one\ntwo\n"),
        ("a: |-\n  one\n\n", "one"),
        ("a: |+\n  one\n\n", "one\n\n"),
        ("a: >\n  one\n  two\n\n  three\n", "one two\nthree\n"),
        ("a: |2\n   x\n", " x\n"),
        ("a: >-\n  x\n    indented\n  y\n", "x\n  indented\ny")
    ])
    func blockScalarChomping(text: String, expected: String) throws {
        let value = try YamlParser.parse(text)?["a"]?.string
        #expect(value == expected)
    }

    @Test func blockScalarStyles() throws {
        #expect(try YamlParser.parse("a: |\n  x\n")?["a"]?.scalar?.style == .literal)
        #expect(try YamlParser.parse("a: >\n  x\n")?["a"]?.scalar?.style == .folded)
    }

    @Test(arguments: [
        (#""\t\n\x41\u00e9\U0001F600\N""#, "\t\nAé😀\u{85}"),
        (#""a \"b\" \\ \/ \0 \_ \L \P""#, "a \"b\" \\ / \u{0} \u{A0} \u{2028} \u{2029}"),
        ("\"a \\\n   b\"", "a b"),
        ("\"one\n  two\"", "one two"),
        ("'it''s'", "it's")
    ])
    func quotedEscapesAndFolding(text: String, expected: String) throws {
        #expect(try YamlParser.parse(text) == .scalar(expected, text.hasPrefix("'") ? .singleQuoted : .doubleQuoted))
    }

    @Test func multilinePlainScalarFolds() throws {
        let tree = try YamlParser.parse("key: first\n  second\n\n  third\n")
        #expect(tree?["key"]?.string == "first second\nthird")
    }

    @Test func commentsAfterValues() throws {
        let tree = try YamlParser.parse("key: value # comment\nother: 2 # c\n# full line\n")
        #expect(tree == .mapping([
            YPair(key: "key", value: .scalar("value", .plain)),
            YPair(key: "other", value: .scalar("2", .plain))
        ]))
    }

    @Test func duplicateKeysKeepOrder() throws {
        let tree = try YamlParser.parse("a: 1\na: 2\n")
        #expect(tree == .mapping([
            YPair(key: "a", value: .scalar("1", .plain)),
            YPair(key: "a", value: .scalar("2", .plain))
        ]))
    }

    @Test(arguments: ["", "# only a comment\n", "---\n", "...\n"])
    func emptyDocumentIsNil(text: String) throws {
        #expect(try YamlParser.parse(text) == nil)
    }

    @Test func bomCrlfAndDocumentMarkers() throws {
        let tree = try YamlParser.parse("\u{FEFF}--- \r\na: 1\r\nb: 2\r\n...\r\n")
        #expect(tree == .mapping([
            YPair(key: "a", value: .scalar("1", .plain)),
            YPair(key: "b", value: .scalar("2", .plain))
        ]))
    }

    @Test func tabInIndentationReportsPosition() {
        do {
            _ = try YamlParser.parse("key:\n\tvalue")
            Issue.record("tab v odsazení měl selhat")
        } catch let error as CoreError {
            #expect(error.code == .yamlInvalid)
            #expect(error.detail.hasPrefix("řádek 2, sloupec 1"))
        } catch {
            Issue.record("neočekávaná chyba: \(error)")
        }
    }

    @Test(arguments: [
        "a: 1\n  b: 2\n",
        "- a\nb: c\n",
        "a: b: c\n",
        "a: 'x' y\n",
        "a: &x 1\n",
        "a: [1, 2]\n",
        "a: \"\\q\"\n",
        "a: \"open\n"
    ])
    func invalidInputThrowsYamlInvalid(text: String) {
        #expect(throws: CoreError.self) { try YamlParser.parse(text) }
    }

    @Test func blockScalarInSequenceItem() throws {
        let tree = try YamlParser.parse("- |\n  line\n- next\n")
        #expect(tree == .sequence([.scalar("line\n", .literal), .scalar("next", .plain)]))
    }
}

/// Porovnání s Yams: stejný strom jako `Yams.compose`, jen pro skaláry, mapy a sekvence.
struct YamlParserYamsTests {
    /// Soubory s flow stylem. Ten zatím parser nepodporuje a má vracet chybu.
    private static let flowFixtures: Set<String> = ["cycle31.yaml", "petstore3.yaml"]

    private static let samples: [String] = [
        "name: demo\nservers:\n  - url: http://a\n    tags:\n      - x\n      - y\n  - url: http://b\n",
        "key:\n- a\n- - x\n  - y\nnext: 1\n",
        "a: |\n  one\n  two\n",
        "a: |-\n  one\n\n",
        "a: |+\n  one\n\n",
        "a: >\n  one\n  two\n\n  three\n",
        "a: >-\n  x\n    indented\n  y\n",
        "a: |2\n   x\n",
        "- |\n  line\n- next\n",
        "k: \"tab\\tnl\\nhex\\x41 uni\\u00e9 \\U0001F600\"\n",
        "k: 'it''s'\n",
        "k: \"one\n  two\n\n  three\"\n",
        "k: first\n  second\n\n  third\n",
        "k: value # comment\n# line\nother: 2 # c\n",
        "\"quoted key\": 1\n'single': 2\n",
        "--- \na: ~\nb:\nc: null\nd: 1.5\ne: true\n...\n",
        "list:\n  - name: a\n    items:\n    - x\n    - y\n  - name: b\n",
        "a:\n  b:\n    c: deep\n  d: shallow\ne: top\n",
        "k: v\r\nn: 2\r\n",
        "- - - deep\n",
        "a: \"\"\n"
    ]

    @Test(arguments: samples)
    func samplesMatchYams(text: String) throws {
        #expect(try YamlParser.parse(text) == yamsTree(text))
    }

    @Test func writerOutputMatchesYams() throws {
        let node = YNode.map([
            YEntry(key: "name", value: .string("demo: x")),
            YEntry(key: "tags", value: .seq([.string("a"), .int(3), .bool(true)])),
            YEntry(key: "nested", value: .map([YEntry(key: "k", value: .string("line\nbreak"))]))
        ])
        let text = YAMLWriter.document(node)
        #expect(try YamlParser.parse(text) == yamsTree(text))
    }

    @Test(arguments: fixtureFiles())
    func fixturesMatchYams(url: URL) throws {
        let text = try String(contentsOf: url, encoding: .utf8)
        if Self.flowFixtures.contains(url.lastPathComponent) {
            #expect(throws: CoreError.self) { try YamlParser.parse(text) }
            return
        }
        #expect(try YamlParser.parse(text) == yamsTree(text))
    }

    private func yamsTree(_ text: String) -> YamlTree? {
        guard let node = try? Yams.compose(yaml: text) else { return nil }
        return Self.tree(from: node)
    }

    private static func fixtureFiles() -> [URL] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "Fixtures")
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        let all = enumerator?.compactMap { $0 as? URL } ?? []
        return all.filter { ["yaml", "yml"].contains($0.pathExtension) }.sorted { $0.path < $1.path }
    }

    private static func tree(from node: Node) -> YamlTree? {
        switch node {
        case .scalar(let scalar):
            return .scalar(scalar.string, style(scalar.style))
        case .sequence(let sequence):
            var items: [YamlTree] = []
            for item in sequence {
                guard let tree = tree(from: item) else { return nil }
                items.append(tree)
            }
            return .sequence(items)
        case .mapping(let mapping):
            var pairs: [YPair] = []
            for (key, value) in mapping {
                guard case .scalar(let keyScalar) = key, let tree = tree(from: value) else { return nil }
                pairs.append(YPair(key: keyScalar.string, value: tree))
            }
            return .mapping(pairs)
        case .alias:
            return nil
        }
    }

    private static func style(_ style: Node.Scalar.Style) -> ScalarStyle {
        switch style {
        case .singleQuoted: .singleQuoted
        case .doubleQuoted: .doubleQuoted
        case .literal: .literal
        case .folded: .folded
        default: .plain
        }
    }
}
