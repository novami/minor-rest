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
        "a: [1, 2\n",
        "a: {b: 1\n",
        "a: [1,,2]\n",
        "a: [1, 2] x\n",
        "a: *missing\n",
        "a: \"\\q\"\n",
        "a: \"open\n"
    ])
    func invalidInputThrowsYamlInvalid(text: String) {
        #expect(throws: CoreError.self) { try YamlParser.parse(text) }
    }

    @Test func jsonDocument() throws {
        let tree = try YamlParser.parse(#"{"name": "demo", "tags": ["a", 1, true, null], "n": {"x": 1.5}}"#)
        #expect(tree == .mapping([
            YPair(key: "name", value: .scalar("demo", .doubleQuoted)),
            YPair(key: "tags", value: .sequence([
                .scalar("a", .doubleQuoted), .scalar("1", .plain), .scalar("true", .plain), .scalar("null", .plain)
            ])),
            YPair(key: "n", value: .mapping([YPair(key: "x", value: .scalar("1.5", .plain))]))
        ]))
        #expect(try YamlParser.parse(#"{"a":1,"b":"x"}"#)?["b"]?.string == "x")
    }

    @Test func flowCollectionsInBlock() throws {
        let text = """
        list: [a, b, [c]]
        map: {a: 1, "b": [2], c}
        multi: [x,
          y, # comment
          z,
        ]
        empty: {}
        after: done
        """
        #expect(try YamlParser.parse(text) == .mapping([
            YPair(key: "list", value: .sequence([
                .scalar("a", .plain), .scalar("b", .plain), .sequence([.scalar("c", .plain)])
            ])),
            YPair(key: "map", value: .mapping([
                YPair(key: "a", value: .scalar("1", .plain)),
                YPair(key: "b", value: .sequence([.scalar("2", .plain)])),
                YPair(key: "c", value: .scalar("", .plain))
            ])),
            YPair(key: "multi", value: .sequence([.scalar("x", .plain), .scalar("y", .plain), .scalar("z", .plain)])),
            YPair(key: "empty", value: .mapping([])),
            YPair(key: "after", value: .scalar("done", .plain))
        ]))
    }

    @Test func anchorsAndAliasesCopyValues() throws {
        let text = """
        base: &b
          x: 1
        copy: *b
        name: &n first
        again: *n
        items: &i
          - a
        use: *i
        """
        let tree = try YamlParser.parse(text)
        let base = YamlTree.mapping([YPair(key: "x", value: .scalar("1", .plain))])
        #expect(tree?["base"] == base)
        #expect(tree?["copy"] == base)
        #expect(tree?["again"] == .scalar("first", .plain))
        #expect(tree?["use"] == .sequence([.scalar("a", .plain)]))
    }

    @Test func mergeKeyKeepsExplicitKeysAndOrder() throws {
        let text = """
        base: &b {a: 1, b: 2}
        other: &o {b: 3, c: 4}
        one:
          <<: *b
          b: explicit
        seq:
          <<: [*b, *o]
          d: 5
        """
        let tree = try YamlParser.parse(text)
        #expect(tree?["one"] == .mapping([
            YPair(key: "a", value: .scalar("1", .plain)),
            YPair(key: "b", value: .scalar("explicit", .plain))
        ]))
        #expect(tree?["seq"] == .mapping([
            YPair(key: "c", value: .scalar("4", .plain)),
            YPair(key: "a", value: .scalar("1", .plain)),
            YPair(key: "b", value: .scalar("2", .plain)),
            YPair(key: "d", value: .scalar("5", .plain))
        ]))
    }

    @Test func undefinedAliasReportsPosition() {
        do {
            _ = try YamlParser.parse("a: 1\nb: *missing\n")
            Issue.record("neexistující alias měl selhat")
        } catch let error as CoreError {
            #expect(error.code == .yamlInvalid)
            #expect(error.detail.hasPrefix("řádek 2, sloupec 4"))
        } catch {
            Issue.record("neočekávaná chyba: \(error)")
        }
    }

    @Test func tagsAreIgnoredAndStrKeepsString() throws {
        let tree = try YamlParser.parse("a: !!str 1\nb: !!str ~\nc: !custom 2\n")
        #expect(tree?["a"] == .scalar("1", .singleQuoted))
        #expect(tree?["a"]?.int == nil)
        #expect(tree?["b"]?.isNull == false)
        #expect(tree?["c"]?.int == 2)
    }

    @Test func blockScalarInSequenceItem() throws {
        let tree = try YamlParser.parse("- |\n  line\n- next\n")
        #expect(tree == .sequence([.scalar("line\n", .literal), .scalar("next", .plain)]))
    }
}

/// Porovnání s Yams: stejný strom jako `Yams.compose`, jen pro skaláry, mapy a sekvence.
struct YamlParserYamsTests {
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
        "a: \"\"\n",
        "list: [a, b, [c]]\nmap: {a: 1, \"b\": [2], c}\n",
        "k: [\n  x,\n  y, # c\n  z,\n]\nafter: {}\n",
        "k: {\"a\":1, \"b\":\"x\"}\n",
        "k: [a b\n  c, d]\n",
        "k: {a: &x 1, b: *x}\n",
        "base: &b\n  x: 1\ncopy: *b\nseq: &s [1, 2]\nlist: *s\n",
        "- &a x\n- *a\n"
    ]

    @Test(arguments: samples)
    func samplesMatchYams(text: String) throws {
        #expect(try YamlParser.parse(text) == yamsTree(text))
    }

    /// Merge klíč Yams neslučuje při `compose`, proto se porovnává až s výsledkem `Yams.load`.
    @Test func mergeKeyMatchesYamsLoad() throws {
        let text = """
        base: &b {a: 1, b: 2}
        other: &o {b: 3, c: 4}
        one:
          <<: *b
          b: explicit
        seq:
          <<: [*b, *o]
          d: 5
        """
        let loaded = try Yams.load(yaml: text) as? [String: Any]
        let one = loaded?["one"] as? [String: Any]
        #expect(one?["a"] as? Int == 1)
        #expect(one?["b"] as? String == "explicit")
        let seq = loaded?["seq"] as? [String: Any]
        #expect(seq?["a"] as? Int == 1)
        #expect(seq?["b"] as? Int == 2)
        #expect(seq?["c"] as? Int == 4)
        #expect(seq?["d"] as? Int == 5)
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
        return all.filter { ["yaml", "yml", "json"].contains($0.pathExtension) }.sorted { $0.path < $1.path }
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

/// Limity hloubky a rozvinutí aliasů, chybové hlášky a deterministický fuzz.
struct YamlParserLimitsTests {
    @Test(arguments: [
        String(repeating: "[", count: 600) + String(repeating: "]", count: 600),
        String(repeating: "- ", count: 600) + "x"
    ])
    func deepNestingFailsWithError(text: String) {
        #expect(yamlError(text)?.code == .yamlInvalid)
    }

    @Test func moderateNestingParses() throws {
        let text = String(repeating: "[", count: 100) + String(repeating: "]", count: 100)
        #expect(try YamlParser.parse(text) != nil)
    }

    /// Alias se rozvine do kopie, bez limitu by 9^8 odkazů zabralo čas a paměť.
    @Test func aliasExpansionIsLimited() {
        var text = "l0: &l0 [x, x, x, x, x, x, x, x, x]\n"
        for level in 1...7 {
            let refs = Array(repeating: "*l\(level - 1)", count: 9).joined(separator: ", ")
            text += "l\(level): &l\(level) [\(refs)]\n"
        }
        text += "last: *l7\n"
        #expect(yamlError(text)?.detail.contains("limit") == true)
    }

    @Test func errorsContainLineAndSnippet() {
        let error = yamlError("a: 1\nb: [1, 2\n")
        #expect(error?.detail.hasPrefix("řádek 2, sloupec") == true)
        #expect(error?.detail.hasSuffix("„b: [1, 2“") == true)
        let long = yamlError("k: [" + String(repeating: "a ", count: 60) + "\n")
        #expect(long?.detail.contains("…“") == true)
    }

    @Test func controlCharactersAreRejected() {
        #expect(yamlError("a: \u{1}\n")?.detail.contains("řídicí znak") == true)
        #expect(yamlError("a: 1\rb: 2\n")?.code == .yamlInvalid)
    }

    @Test(arguments: [("1:30", 90), ("190:20:30", 685_230), ("-0", 0), ("0x1F", 31), ("1_000", 1000)])
    func intResolutionMatchesYams(text: String, expected: Int) throws {
        #expect(try YamlParser.parse("a: \(text)\n")?["a"]?.int == expected)
    }

    @Test func sexagesimalFloat() throws {
        #expect(try YamlParser.parse("a: 1:30.5\n")?["a"]?.float == 90.5)
    }

    @Test func directiveBeforeDocumentStart() throws {
        #expect(try YamlParser.parse("%YAML 1.2\n---\na: 1\n")?["a"]?.string == "1")
        #expect(yamlError("%YAML 1.2\na: 1\n")?.code == .yamlInvalid)
    }

    /// Fuzz: 2000 seedovaných mutací platných dokumentů. Parser musí vždy skončit výsledkem nebo `CoreError`.
    @Test func mutatedDocumentsFailOnlyWithCoreError() {
        let seeds = [
            "name: demo\nservers:\n  - url: http://a\n    tags: [x, y]\n  - url: http://b\n",
            "a: |\n  one\n  two\nb: >-\n  folded\n    indented\n",
            "base: &b {a: 1, \"b\": 'two'}\nmerged:\n  <<: *b\n  c: \"\\u00e9 \\t\"\n",
            "- &x 1\n- *x\n- ~\n- 2001-12-14\n- .inf\n",
            "%YAML 1.2\n---\nk: [a, {b: c}]\n...\n"
        ]
        let alphabet = Array(":-?[]{}'\"|>&*!#%,.\t \n\\~é0")
        var rng = SplitMix64(state: 2026)
        for _ in 0..<2000 {
            var chars = Array(seeds[rng.below(seeds.count)])
            for _ in 0..<(1 + rng.below(3)) {
                switch rng.below(4) {
                case 0 where !chars.isEmpty:
                    chars.remove(at: rng.below(chars.count))
                case 1:
                    chars.insert(alphabet[rng.below(alphabet.count)], at: rng.below(chars.count + 1))
                case 2 where !chars.isEmpty:
                    let start = rng.below(chars.count)
                    let copy = Array(chars[start..<min(chars.count, start + 1 + rng.below(20))])
                    chars.insert(contentsOf: copy, at: start + copy.count)
                default:
                    chars = Array(chars.prefix(rng.below(chars.count + 1)))
                }
            }
            let text = String(chars)
            do {
                _ = try YamlParser.parse(text)
            } catch is CoreError {
                continue
            } catch {
                Issue.record("neočekávaná chyba u vstupu \(text.debugDescription): \(error)")
            }
        }
    }

    private func yamlError(_ text: String) -> CoreError? {
        do {
            _ = try YamlParser.parse(text)
            return nil
        } catch {
            return error as? CoreError
        }
    }
}

/// Deterministický generátor pro fuzz testy.
private struct SplitMix64 {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }

    mutating func below(_ bound: Int) -> Int {
        bound > 0 ? Int(next() % UInt64(bound)) : 0
    }
}
