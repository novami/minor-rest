import XCTest

@testable import MinorREST

final class OpenAPIImportTests: XCTestCase {
    private func spec(_ name: String) async throws -> APISpec {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let url = dir.appending(path: "Fixtures/OpenAPI/\(name)")
        return try await OpenAPIImport.load(source: url)
    }

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "minorrest-import-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func requestFiles(_ project: ProjectInfo) -> Int {
        let files = FileManager.default.enumerator(atPath: project.path)?.allObjects as? [String] ?? []
        return files.filter { $0.hasSuffix(".req.yaml") }.count
    }

    func testPetstoreProjectHasFoldersAndBaseUrl() async throws {
        for name in ["petstore2.json", "petstore3.yaml"] {
            let spec = try await spec(name)
            let result = try OpenAPIImport.importProject(spec, in: try tempDir(), secrets: MemorySecrets())
            XCTAssertGreaterThan(result.requestCount, 0, name)
            XCTAssertEqual(requestFiles(result.project), result.requestCount, name)
            let project = try Project.open(URL(fileURLWithPath: result.project.path))
            let env = try project.listEnvironments().first { $0.id == result.environmentID }
            XCTAssertEqual(env?.name, "Default", name)
            XCTAssertFalse(env?.vars.first { $0.name == "baseUrl" }?.value.isEmpty ?? true, name)
        }
    }

    func testImportIntoExistingProjectCreatesFolder() async throws {
        let spec = try await spec("petstore3.yaml")
        let project = try Project.create(name: "Existing", in: try tempDir())
        let result = try OpenAPIImport.importFolder(spec, into: project)
        XCTAssertEqual(requestFiles(project.info), result.requestCount)
    }

    /// Bearer z definice je jednou, jako zamčená hlavička složky, requesty ji dědí.
    func testBearerSchemeBecomesInheritedHeader() async throws {
        let spec = try await spec("petstore3.yaml")
        let project = try Project.create(name: "Hdr", in: try tempDir())
        let result = try OpenAPIImport.importFolder(spec, into: project)
        let root = URL(fileURLWithPath: result.project.path)
        let files = (FileManager.default.enumerator(atPath: root.path)?.allObjects as? [String] ?? [])
            .filter { $0.hasSuffix(".yaml") }
        let texts = try files.map { try String(contentsOf: root.appending(path: $0), encoding: .utf8) }
        XCTAssertEqual(texts.filter { $0.contains("Bearer {{token}}") }.count, 1)
    }

    func testCyclicSchemaDoesNotHang() async throws {
        let spec = try await spec("cycle31.yaml")
        XCTAssertEqual(spec.title, "Cycle")
        XCTAssertEqual(spec.operations.map { "\($0.method) \($0.path)" }, ["POST /nodes"])
    }

    func testPetstore3KeyPropertiesSurviveParsing() async throws {
        let spec = try await spec("petstore3.yaml")
        XCTAssertEqual(spec.title, "Petstore 3")
        XCTAssertEqual(spec.description, "d")
        XCTAssertEqual(spec.servers.map(\.url), ["https://prod.example.com/api/v3", "http://localhost:8080/api"])
        XCTAssertEqual(spec.auth?.type, AuthType.bearer)
        let ops = spec.operations.map { "\($0.method) \($0.path)" }
        XCTAssertEqual(ops, ["PUT /pet", "GET /pet", "POST /user/:name/avatar"])
        XCTAssertEqual(spec.operations[1].query.map(\.name), ["status", "page", "q"])
        XCTAssertEqual(spec.operations[1].query.map(\.enabled), [true, false, true])
        XCTAssertEqual(spec.operations[2].pathParams.map(\.value), ["bob"])
        XCTAssertEqual(spec.operations[2].auth?.type, AuthType.basic)
    }
}

final class PostmanImportTests: XCTestCase {
    func testCollectionMapsFoldersAuthBodyAndVariables() async throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let spec = try await OpenAPIImport.load(source: dir.appending(path: "Fixtures/Postman/collection.json"))
        XCTAssertTrue(spec.postman)
        XCTAssertEqual(spec.title, "Demo")
        XCTAssertEqual(spec.auth?.type, AuthType.bearer)
        XCTAssertEqual(spec.varValues.map(\.name), ["baseUrl", "token"])
        XCTAssertEqual(spec.operations.map(\.tag), ["Users", "Users", ""])
        let list = spec.operations[0]
        XCTAssertEqual(list.url, "{{baseUrl}}/users")
        XCTAssertEqual(list.query.map(\.enabled), [true, false])
        XCTAssertNil(list.auth)
        let create = spec.operations[1]
        XCTAssertEqual(create.auth?.type, AuthType.none)
        XCTAssertEqual(create.body?.type, BodyType.json)
        XCTAssertEqual(spec.operations[2].body?.multipart.map(\.kind), ["file", "text"])
        XCTAssertEqual(spec.warnings, ["scripts"])
    }
}
