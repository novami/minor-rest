import Foundation
import Testing

@testable import MinorREST

struct FolderSecretsTests {
    @Test func folderAndProjectSecretsStayOutOfYaml() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "minorrest-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let project = try Project.create(name: "Demo", in: dir)
        project.secrets = MemorySecrets()
        let folder = try project.createFolder(parent: "", name: "f")
        var config = try project.loadFolderConfig(folder.rel)
        config.auth = Auth(type: AuthType.bearer, bearer: BearerAuth(token: "folder-token"))
        try project.saveFolderConfig(folder.rel, config)
        var main = project.config
        main.vars = [Var(name: "password", value: "project-pass", secret: true)]
        try project.saveConfig(main)

        func yaml(_ rel: String) throws -> String {
            try String(contentsOf: project.root.appending(path: rel), encoding: .utf8)
        }
        #expect(!(try yaml(folder.rel + "/_folder.yaml")).contains("folder-token"))
        #expect(!(try yaml(ProjectFormat.projectFile)).contains("project-pass"))
        #expect(try project.loadFolderConfig(folder.rel).headers.first?.value == "Bearer folder-token")
        #expect(project.config.vars.first?.value == "project-pass")

        let copy = try project.duplicate(folder.rel)
        #expect(try project.loadFolderConfig(copy.rel).headers.first?.value == "Bearer folder-token")
        #expect(try project.loadFolderConfig(copy.rel).id != project.loadFolderConfig(folder.rel).id)
    }

    @Test func removedSecretVarIsDeletedFromKeychain() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "minorrest-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let project = try Project.create(name: "Demo", in: dir)
        let store = MemorySecrets()
        project.secrets = store
        let node = try project.createRequest(parent: "", name: "r")
        var request = try project.loadRequest(node.rel)
        request.vars = [Var(name: "pw", value: "s3cret", secret: true)]
        try project.saveRequest(node.rel, request)
        let account = "\(project.config.id)/req/\(request.id)/var.pw"
        #expect(try store.get(account: account) == "s3cret")

        request.vars = []
        try project.saveRequest(node.rel, request)
        #expect(try store.get(account: account) == nil)
    }
}
