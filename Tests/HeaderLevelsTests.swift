import Foundation
import Testing

@testable import MinorREST

/// Úrovně hlaviček, přednost Auth, zámeček a převod Bearer a API klíče.
struct HeaderLevelsTests {
    private func input(
        _ request: Request, project: ProjectConfig = ProjectConfig(), folder: FolderConfig? = nil
    ) -> PrepareInput {
        var request = request
        (request.method, request.url) = ("GET", "http://h")
        return PrepareInput(
            request: request, project: project, folders: folder.map { [PrepareFolder(rel: "f", config: $0)] } ?? [])
    }

    private func value(_ prepared: Prepared, _ name: String) -> String? {
        prepared.request.headers.first { $0.name == name }?.value
    }

    @Test func closerLevelWins() async throws {
        let levels = ["global", "project", "environment", "folder", "request"]
        for count in 1...levels.count {
            let rows = levels.enumerated().map { i, name in i < count ? [KeyValue(name: "X-Level", value: name)] : [] }
            var input = input(
                Request(headers: rows[4]), project: ProjectConfig(headers: rows[1]),
                folder: FolderConfig(headers: rows[3]))
            input.globalHeaders = rows[0]
            input.environmentHeaders = rows[2]
            #expect(value(try await Prepare.prepare(input), "X-Level") == levels[count - 1])
        }
    }

    @Test func closerAuthReplacesInheritedAuthorization() async throws {
        let project = ProjectConfig(headers: [
            KeyValue(name: "Authorization", value: "Bearer t"), KeyValue(name: "X-Key", value: "k", secret: true),
            KeyValue(name: "X-Open", value: "o")
        ])
        let basic = Auth(type: AuthType.basic, basic: BasicAuth(username: "u", password: "p"))
        let own = try await Prepare.prepare(input(Request(auth: basic), project: project))
        #expect(value(own, "Authorization") == "Basic dTpw")
        #expect(value(own, "X-Key") == "k")

        let none = try await Prepare.prepare(input(Request(auth: Auth(type: AuthType.none)), project: project))
        #expect(none.request.headers.map(\.name) == ["X-Open"])

        let empty = try await Prepare.prepare(input(Request(auth: Auth(type: AuthType.basic)), project: project))
        #expect(value(empty, "Authorization") == "Bearer t")

        // Hlavička blíž než auth projektu má přednost.
        let folder = FolderConfig(headers: [KeyValue(name: "Authorization", value: "Bearer f")])
        let closer = try await Prepare.prepare(input(Request(), project: ProjectConfig(auth: basic), folder: folder))
        #expect(value(closer, "Authorization") == "Bearer f")
    }

    @Test func lockedHeaderIsMaskedAndGlobalOneNeedsConsent() async throws {
        var input = input(Request())
        input.globalHeaders = [KeyValue(name: "X-Key", value: "Token abc", secret: true)]
        let prepared = try await Prepare.prepare(input)
        #expect(prepared.secrets.contains("abc"))
        #expect(prepared.request.sensitiveHeaders == ["X-Key"])

        input.allowGlobals = { host, names in !(host == "h" && names == ["X-Key:"]) }
        await #expect(throws: CoreError.self) { try await Prepare.prepare(input) }
    }

    @Test func tokensMoveToLockedHeaders() {
        var headers: [KeyValue] = []
        var auth = Auth(type: AuthType.bearer, bearer: BearerAuth(token: "{{token}}"))
        auth.moveTokens(to: &headers)
        #expect(auth == Auth(type: AuthType.none))
        #expect(headers == [KeyValue(name: "Authorization", value: "Bearer {{token}}", secret: true)])
        #expect(headers.first?.hasLiteralSecret == false)

        var query = Auth(type: AuthType.apiKey, apiKey: APIKeyAuth(key: "k", value: "v", location: "query"))
        query.moveTokens(to: &headers)
        #expect(query.type == AuthType.apiKey)
        #expect(headers.count == 1)
    }

    @Test func lockedHeadersStayOutOfYamlOnEveryLevel() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "minorrest-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = MemorySecrets()
        let project = try Project.create(name: "Demo", in: dir)
        project.secrets = store
        let rows = [
            KeyValue(name: "X-Key", value: "top-secret", secret: true),
            KeyValue(name: "X-Ref", value: "{{key}}", secret: true)
        ]
        let node = try project.createRequest(parent: "", name: "r")
        var request = try project.loadRequest(node.rel)
        request.headers = rows
        try project.saveRequest(node.rel, request)
        let env = try project.saveEnvironment(EnvironmentConfig(name: "Dev", headers: rows), secrets: store)
        try Globals.save(GlobalsFile(headers: rows), to: dir, secrets: store)

        let files = try FileManager.default.subpathsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".yaml") }
        let yaml = try files.map { try String(contentsOf: dir.appending(path: $0), encoding: .utf8) }.joined()
        #expect(!yaml.contains("top-secret"))
        #expect(yaml.contains("{{key}}"))
        #expect(try project.loadRequest(node.rel).headers == rows)
        let listed = try #require(try project.listEnvironments().first)
        #expect(try project.fillingSecrets(listed, secrets: store).headers == rows)
        #expect(try Globals.fill(try Globals.load(from: dir), secrets: store).headers == rows)

        request.headers = []
        try project.saveRequest(node.rel, request)
        try project.deleteEnvironment(id: env.id, secrets: store)
        try Globals.save(GlobalsFile(), to: dir, secrets: store)
        #expect(store.all.isEmpty)
    }

    /// Hodnota uložená dřív podle pořadí řádku se načte a po uložení přejde pod název.
    @Test func valueStoredByRowIndexIsRead() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "minorrest-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let project = try Project.create(name: "Demo", in: dir)
        let node = try project.createRequest(parent: "", name: "r")
        var request = try project.loadRequest(node.rel)
        request.headers = [
            KeyValue(name: "Accept", value: "*/*"), KeyValue(name: "Authorization", value: RequestSecrets.marker)
        ]
        try FileIO.writeYAML(request, to: try project.absoluteURL(node.rel))
        let owner = RequestSecrets.owner(project.config.id, "req", request.id)
        let store = MemorySecrets(["\(owner)/header.1": "Bearer old"])
        project.secrets = store

        let loaded = try project.loadRequest(node.rel)
        #expect(loaded.headers.last?.value == "Bearer old")
        try project.saveRequest(node.rel, loaded)
        #expect(store.all == ["\(owner)/header/authorization": "Bearer old"])
    }

    /// Uložení na Macu bez hodnoty v Keychainu nesmí značku smazat, smazání známé hodnoty ano.
    @Test(arguments: [false, true])
    func markerSurvivesSaveWithoutKeychainValue(known: Bool) throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "minorrest-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let project = try Project.create(name: "Demo", in: dir)
        project.secrets = MemorySecrets()
        let node = try project.createRequest(parent: "", name: "r")
        var request = try project.loadRequest(node.rel)
        request.headers = [KeyValue(name: "X-Key", value: "abc", secret: true)]
        try project.saveRequest(node.rel, request)

        if !known { project.secrets = MemorySecrets() }
        request.headers[0].value = ""
        try project.saveRequest(node.rel, request)
        let yaml = try String(contentsOf: try project.absoluteURL(node.rel), encoding: .utf8)
        #expect(yaml.contains(RequestSecrets.marker) == !known)
    }

    @Test func bulkEditHidesLockedValuesAndKeepsThem() {
        let rows = [
            KeyValue(name: "X-Key", value: "abc", secret: true), KeyValue(name: "X-Key", value: "def", secret: true),
            KeyValue(name: "Accept", value: "*/*")
        ]
        let text = KVBulk.text(rows, hideSecrets: true)
        #expect(!text.contains("abc") && !text.contains("def"))
        #expect(KVBulk.parse(text, prev: rows) == rows)
    }
}
