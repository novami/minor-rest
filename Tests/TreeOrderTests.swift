import Foundation
import Testing

@testable import MinorREST

struct TreeOrderTests {
    @Test func movesAndSortsSeveralRequests() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let project = try Project.create(name: "p", in: dir)
        project.secrets = MemorySecrets()
        let folder = try project.createFolder(parent: "", name: "f")
        let rels = try ["c", "a", "b"].map { try project.createRequest(parent: "", name: $0).rel }

        _ = try project.move([rels[0], rels[2]], to: folder.rel, index: 0)
        var tree = try project.loadTree()
        #expect(tree.find(folder.rel)?.children.map(\.name) == ["c", "b"])
        #expect(tree.children.filter { $0.kind == .request }.map(\.seq) == [1])

        try project.sort(folder.rel, by: .name)
        tree = try project.loadTree()
        #expect(tree.find(folder.rel)?.children.map(\.name) == ["b", "c"])
    }

    @Test func methodOrderThenName() {
        let nodes = [("x", "DELETE"), ("b", "GET"), ("z", "PURGE"), ("a", "GET"), ("p", "POST")]
            .map { TreeNode(kind: .request, rel: $0.0, name: $0.0, method: $0.1) }
        #expect(SortKey.method.sorted(nodes).map(\.name) == ["a", "b", "p", "x", "z"])
    }

    @Test func moveIndexSkipsUnchangedOrder() {
        let kids = ["a", "b", "c"].map { TreeNode(kind: .request, rel: $0, name: $0) }
        var root = TreeNode(kind: .folder, rel: "", name: "")
        root.children = kids
        #expect(root.moveIndex(of: [kids[0], kids[1]], before: 2) == nil)
        #expect(root.moveIndex(of: [kids[0], kids[2]], before: nil) == 1)
    }
}
