import Foundation
import Testing

@testable import MinorREST

struct ResponseFixTests {
    @Test func cutCharacterDoesNotBreakText() {
        let cut = Data("žluťoučký kůň".utf8).dropLast(1)
        #expect(ContentSniff.toUTF8(Data(cut), "utf-8") == "žluťoučký ků")
        #expect(ContentSniff.toUTF8(Data([0xE8, 0x61]), "windows-1250") == "ča")
    }

    @Test func officeDocumentIsBinaryAndMetaCharsetIgnoresCase() {
        let type = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        #expect(ContentSniff.sniff(type, Data([0x50, 0x4B, 0x03, 0x04, 0x00])).binary)
        let html = Data(#"<META CHARSET="ISO-8859-2">"#.utf8)
        #expect(ContentSniff.sniff("text/html", html).charset == "iso-8859-2")
    }

    @Test func diffIsShortestAndBoundedForLargeInput() {
        let small = LineDiff.diff(["a", "b", "c", "d"], ["a", "x", "c", "d", "e"])
        #expect(LineDiff.render(small) == "  a\n- b\n+ x\n  c\n  d\n+ e")
        #expect(LineDiff.diff([], ["a"]) == [.init(kind: .added, text: "a")])
        #expect(LineDiff.diff(["a"], ["a"]).allSatisfy { $0.kind == .same })

        let old = ["same"] + (0..<20_000).map { "a\($0)" }
        let new = ["same"] + (0..<20_000).map { "b\($0)" }
        let lines = LineDiff.diff(old, new)
        #expect(lines.count == 40_001)
        #expect(lines.first?.kind == .same)
    }

    @Test func unclosedTagsHaveBoundedIndent() {
        let out = MarkupFormatter.format(String(repeating: "<p>x", count: 20_000), html: true)
        #expect(out.utf8.count < 10_000_000)
    }

    @Test func versionNumberComesFromFileName() throws {
        let dir = URL.temporaryDirectory.appending(path: "responses-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = Responses(dir: dir)
        try store.save(SavedResponse(), body: Data("x".utf8))
        let first = dir.appending(path: "v0001.yaml")
        try FileManager.default.copyItem(at: first, to: dir.appending(path: "v0002.yaml"))
        try FileManager.default.copyItem(at: first, to: dir.appending(path: "v\(Int.max).yaml"))
        #expect(try store.save(SavedResponse(), body: nil).version == 3)
        #expect(store.list().map(\.version) == [3, 2, 1])
    }

    @Test func savingNewEnvironmentTwiceKeepsOneFile() throws {
        let root = URL.temporaryDirectory.appending(path: "envs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let project = try Project.create(name: "P", in: root, trash: { _ in })
        var env = EnvironmentConfig(name: "dev")
        env.id = ULID.make()
        for _ in 0..<2 { try project.saveEnvironment(env, secrets: MemorySecrets()) }
        #expect(try project.listEnvironments().map(\.id) == [env.id])
    }

    @Test func schemeIsRecognizedOnlyAtStart() throws {
        for raw in ["x.test/web/http://y.test", "x.test//a"] {
            #expect(try URLBuilder.build(raw, path: [], query: [], resolver: Resolver()) == "http://" + raw)
        }
    }
}
