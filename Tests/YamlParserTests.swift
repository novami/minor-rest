import Foundation
import Testing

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

    @Test func duplicateKeyIsRejectedWithPosition() {
        let error = yamlError("a: 1\nb: 2\na: 3\n")
        #expect(error?.code == .yamlInvalid)
        #expect(error?.detail.contains("line 3, column 1: duplicate key \"a\"") == true)
    }

    @Test(arguments: [
        "{a: 1, a: 2}\n",
        "x:\n  a: 1\n  a: 2\n",
        "? a\n: 1\n? a\n: 2\n",
        "- {k: 1, k: 2}\n"
    ])
    func duplicateKeysInFlowAndNestedMapsAreRejected(text: String) {
        #expect(yamlError(text)?.code == .yamlInvalid)
    }

    /// Mapa nad osm klíčů se kontroluje přes Set, duplicita až na konci se musí najít.
    @Test func duplicateKeyInLargeMapIsRejected() throws {
        let unique = (1...12).map { "k\($0): \($0)" }.joined(separator: "\n")
        let tree = try YamlParser.parse(unique + "\n")
        #expect(tree?.mapping?.map(\.key) == (1...12).map { "k\($0)" })
        #expect(yamlError(unique + "\nk7: 0\n")?.detail.contains("duplicate key \"k7\"") == true)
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
            #expect(error.detail.hasPrefix("line 2, column 1"))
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
        "a: \"open\n",
        "a: @x\n",
        "a: `x\n",
        "a: %x\n",
        "- @x\n",
        "[@x]\n",
        "a: !t @x\n"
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

    /// Klíč `<<` je obyčejný klíč, alias se rozvine do kopie hodnoty (jako Yams.compose).
    @Test func mergeKeyIsOrdinaryKey() throws {
        let tree = try YamlParser.parse("base: &b {a: 1}\none:\n  <<: *b\n  c: 2\n")
        #expect(tree?["one"] == .mapping([
            YPair(key: "<<", value: .mapping([YPair(key: "a", value: .scalar("1", .plain))])),
            YPair(key: "c", value: .scalar("2", .plain))
        ]))
    }

    /// Explicitní `?` s blokovým skalárem, bez hodnoty a se složeným klíčem. Složený klíč je kompaktní
    /// flow zápis (`[a, b]`), záměrně místo Yams klíče `?`.
    @Test func explicitAndCompositeKeys() throws {
        let explicit = try YamlParser.parse("? a\n: b\n? |\n  x\n: y\n? c\n")
        #expect(explicit == .mapping([
            YPair(key: "a", value: .scalar("b", .plain)),
            YPair(key: "x\n", value: .scalar("y", .plain)),
            YPair(key: "c", value: .scalar("", .plain))
        ]))
        let composite = try YamlParser.parse("[a, b]: c\n? - k\n  - l\n: {m: 1}\n{n: 1}: x\n")
        #expect(composite == .mapping([
            YPair(key: "[a, b]", value: .scalar("c", .plain)),
            YPair(key: "[k, l]", value: .mapping([YPair(key: "m", value: .scalar("1", .plain))])),
            YPair(key: "{n: 1}", value: .scalar("x", .plain))
        ]))
    }

    /// Plain skalár uvnitř textu zůstává, na začátku ho Yams odmítá.
    @Test func indicatorsInsideScalarsAreAllowed() throws {
        let tree = try YamlParser.parse("a: x@y\nb: x%y\nc: x`y\n")
        #expect(tree?["a"]?.string == "x@y")
        #expect(tree?["b"]?.string == "x%y")
        #expect(tree?["c"]?.string == "x`y")
        do {
            _ = try YamlParser.parse("a: @x\n")
            Issue.record("chyba se neohlásila")
        } catch let error as CoreError {
            #expect(error.detail.hasPrefix("line 1, column 4"))
        }
    }

    @Test func undefinedAliasReportsPosition() {
        do {
            _ = try YamlParser.parse("a: 1\nb: *missing\n")
            Issue.record("neexistující alias měl selhat")
        } catch let error as CoreError {
            #expect(error.code == .yamlInvalid)
            #expect(error.detail.hasPrefix("line 2, column 4"))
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

/// Očekávané stromy pro vzorky, které výše nejsou, a parse všech fixtures.
struct YamlParserSampleTests {
    @Test func quotedKeysStayStrings() throws {
        #expect(try YamlParser.parse("\"quoted key\": 1\n'single': 2\n") == .mapping([
            YPair(key: "quoted key", value: .scalar("1", .plain)),
            YPair(key: "single", value: .scalar("2", .plain))
        ]))
    }

    @Test func documentMarkersAndNullForms() throws {
        #expect(try YamlParser.parse("--- \na: ~\nb:\nc: null\nd: 1.5\ne: true\n...\n") == .mapping([
            YPair(key: "a", value: .scalar("~", .plain)),
            YPair(key: "b", value: .scalar("", .plain)),
            YPair(key: "c", value: .scalar("null", .plain)),
            YPair(key: "d", value: .scalar("1.5", .plain)),
            YPair(key: "e", value: .scalar("true", .plain))
        ]))
    }

    @Test func explicitBlockIndentIndicator() throws {
        #expect(try YamlParser.parse("a: |2\n   x\n") == .mapping([
            YPair(key: "a", value: .scalar(" x\n", .literal))
        ]))
    }

    @Test func nestedCompactSequences() throws {
        #expect(try YamlParser.parse("- - - deep\n") == .sequence([
            .sequence([.sequence([.scalar("deep", .plain)])])
        ]))
    }

    /// Výstup zapisovače se po přečtení vrátí se stejnými hodnotami.
    @Test func writerOutputParsesBack() throws {
        let node = YNode.map([
            YEntry(key: "name", value: .string("demo: x")),
            YEntry(key: "tags", value: .seq([.string("a"), .int(3), .bool(true)])),
            YEntry(key: "nested", value: .map([YEntry(key: "k", value: .string("line\nbreak"))]))
        ])
        let tree = try YamlParser.parse(YAMLWriter.document(node))
        #expect(tree?["name"]?.string == "demo: x")
        #expect(tree?["tags"]?.sequence?.count == 3)
        #expect(tree?["tags"]?.sequence?[1].int == 3)
        #expect(tree?["nested"]?["k"]?.string == "line\nbreak")
    }

    @Test(arguments: fixtureFiles())
    func fixturesParse(url: URL) throws {
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(try YamlParser.parse(text) != nil)
    }

    private static func fixtureFiles() -> [URL] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "Fixtures")
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        let all = enumerator?.compactMap { $0 as? URL } ?? []
        return all.filter { ["yaml", "yml", "json"].contains($0.pathExtension) }.sorted { $0.path < $1.path }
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
        let text = String(repeating: "[", count: 50) + String(repeating: "]", count: 50)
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
        #expect(yamlError(text)?.detail.contains("aliases expand to more than") == true)
    }

    @Test func errorsContainLineAndSnippet() {
        let error = yamlError("a: 1\nb: [1, 2\n")
        #expect(error?.detail.hasPrefix("line 2, column") == true)
        #expect(error?.detail.hasSuffix("\"b: [1, 2\"") == true)
        let long = yamlError("k: [" + String(repeating: "a ", count: 60) + "\n")
        #expect(long?.detail.contains("…\"") == true)
    }

    @Test func controlCharactersAreRejected() {
        #expect(yamlError("a: \u{1}\n")?.detail.contains("control character") == true)
    }

    @Test func loneCarriageReturnIsLineBreak() throws {
        let tree = try YamlParser.parse("a: 1\rb: 2\r\nc: 3\r")
        #expect(tree?["a"]?.string == "1")
        #expect(tree?["b"]?.string == "2")
        #expect(tree?["c"]?.string == "3")
    }

    @Test(arguments: [("1:30", 90), ("190:20:30", 685_230), ("-0", 0), ("0x1F", 31), ("1_000", 1000)])
    func intResolutionBases(text: String, expected: Int) throws {
        #expect(try YamlParser.parse("a: \(text)\n")?["a"]?.int == expected)
    }

    @Test func sexagesimalFloat() throws {
        #expect(try YamlParser.parse("a: 1:30.5\n")?["a"]?.float == 90.5)
    }

    @Test func directiveBeforeDocumentStart() throws {
        #expect(try YamlParser.parse("%YAML 1.2\n---\na: 1\n")?["a"]?.string == "1")
        #expect(yamlError("%YAML 1.2\na: 1\n")?.code == .yamlInvalid)
    }

    @Test func blockScalarKeepsSpacesAndLastLineBreak() throws {
        #expect(try YamlParser.parse("a: |\n  x\n    \n  y\n")?["a"]?.string == "x\n  \ny\n")
        #expect(try YamlParser.parse("a: |\n  x")?["a"]?.string == "x")
        #expect(try YamlParser.parse("a: |+\n  x\n\n")?["a"]?.string == "x\n\n")
    }

    @Test func escapedBreakKeepsEmptyLines() throws {
        #expect(try YamlParser.parse("a: \"x\\\n\n  y\"\n")?["a"]?.string == "x\ny")
    }

    @Test(arguments: ["a: \"x\n---\ny\"\n", "a: 1\n...\nb: 2\n", "...\na: 1\n"])
    func documentMarkersInsideScalarsOrAfterEndAreRejected(text: String) {
        #expect(yamlError(text)?.code == .yamlInvalid)
    }

    /// Chain kotev `[*předchozí]` nesmí vytvořit strom hlubší než limit, jinak by uvolnění přetekla zásobník.
    @Test func deepAliasChainIsRejected() throws {
        func chain(_ count: Int) -> String {
            (["k0: &x0 [1]"] + (1..<count).map { "k\($0): &x\($0) [*x\($0 - 1)]" }).joined(separator: "\n")
        }
        #expect(try YamlParser.parse(chain(20)) != nil)
        #expect(yamlError(chain(200))?.detail.contains("an alias exceeds the depth") == true)
    }

    @Test func colonInsidePlainKeyAndIndicatorStartsAreChecked() throws {
        #expect(try YamlParser.parse("a:b: c\n")?["a:b"]?.string == "c")
        #expect(yamlError("a: ]x\n")?.code == .yamlInvalid)
    }

    @Test func signedAndNonNumericScalarsAreNotNumbers() {
        #expect(YamlTree.scalar("+-5", .plain).int == nil)
        #expect(YamlTree.scalar("inf", .plain).float == nil)
        #expect(YamlTree.scalar("nan", .plain).float == nil)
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
                let tree = try YamlParser.parse(text)
                // Procházení stromu (výpis přes reflexi) nesmí spadnout a opakovaný parse dá stejný výsledek
                _ = tree.map { String(describing: $0) }
                #expect(try YamlParser.parse(text) == tree, "parse není deterministický u \(text.debugDescription)")
            } catch is CoreError {
                continue
            } catch {
                Issue.record("neočekávaná chyba u vstupu \(text.debugDescription): \(error)")
            }
        }
    }
}

private func yamlError(_ text: String) -> CoreError? {
    do { _ = try YamlParser.parse(text); return nil } catch { return error as? CoreError }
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
