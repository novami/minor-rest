import Foundation
import Testing

@testable import MinorREST

@Suite(.serialized)
struct SendSecurityTests {
    /// Cizí projekt se zkopírovaným ID requestu nedostane jeho tajemství; staré účty převezme jen známý projekt.
    @Test(arguments: [false, true])
    func legacySecretIsClaimedOnlyByKnownProject(known: Bool) throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "minorrest-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let project = try Project.create(name: "Demo", in: dir)
        project.secrets = MemorySecrets()
        let node = try project.createRequest(parent: "", name: "Login")
        var request = try project.loadRequest(node.rel)
        request.auth = Auth(type: AuthType.basic, basic: BasicAuth(username: "u", password: "s3cr3t"))
        try project.saveRequest(node.rel, request)

        project.secrets = MemorySecrets(["req/\(request.id)/basic.password": "s3cr3t"])
        project.migrateSecrets(claimLegacy: known)

        #expect(try project.loadRequest(node.rel).auth.basic?.password == (known ? "s3cr3t" : ""))
    }

    @Test(arguments: [nil, false, true] as [Bool?])
    func bodyGoesToAnotherHostOnlyWhenConfirmed(answer: Bool?) async {
        StubProtocol.handler = { req in
            req.url?.host() == "a.test"
                ? StubProtocol.Reply(status: 307, headers: ["Location": "http://b.test/in"])
                : StubProtocol.Reply(status: 200)
        }
        defer { StubProtocol.handler = nil }
        let engine = HTTPEngine(protocolClasses: [StubProtocol.self])
        let request = PreparedRequest(
            method: "POST", url: "http://a.test/login", body: Body(type: BodyType.json, raw: "{}"))
        let confirm = answer.map { allowed -> HTTPEngine.RedirectConfirm in { @Sendable _ in allowed } }

        let result = await engine.send(runID: "r", request, HTTPEngine.Options(), confirm: confirm)

        #expect(result.status == (answer == true ? 200 : 307))
        #expect(result.redirects.count == (answer == true ? 1 : 0))
    }

    @Test(arguments: [false, true])
    func insecureProjectSettingNeedsConsent(allowed: Bool) async throws {
        var request = Request()
        request.url = "https://self.test/x"
        request.settings.verifyTLS = false
        let input = PrepareInput(request: request, allowInsecure: { _ in allowed })

        if allowed {
            let options = try await Prepare.prepare(input).options
            #expect(!options.verifyTLS)
            #expect(options.insecureHosts == ["self.test"])
        } else {
            await #expect(throws: CoreError.self) { try await Prepare.prepare(input) }
        }
    }

    @Test(arguments: [false, true])
    func globalSecretNeedsConsentForItsHost(allowed: Bool) async throws {
        var request = Request()
        request.url = "https://api.test/x"
        request.headers = [KeyValue(name: "X-Key", value: "{{alias}}")]
        var input = PrepareInput(
            request: request, project: ProjectConfig(vars: [Var(name: "alias", value: "{{token}}")]),
            globals: [Var(name: "token", value: "s3cr3t", secret: true)])
        input.allowGlobals = { host, names in host == "api.test" && names == ["token"] && allowed }

        if allowed {
            _ = try await Prepare.prepare(input)
        } else {
            await #expect(throws: CoreError.self) { try await Prepare.prepare(input) }
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func selfReferencingSchemasImportQuickly() throws {
        let props = (0..<30).map { "\"p\($0)\": {\"$ref\": \"#/components/schemas/S\($0 % 8)\"}" }
            .joined(separator: ",")
        let schemas = (0..<8).map { "\"S\($0)\": {\"properties\": {\(props)}}" }.joined(separator: ",")
        let spec = """
            {"openapi": "3.0.0", "paths": {"/a": {"post": {"requestBody": {"content": {"application/json": \
            {"schema": {"$ref": "#/components/schemas/S0"}}}}}}}, "components": {"schemas": {\(schemas)}}}
            """
        #expect(try OpenAPIImport.parse(spec).operations.first?.body?.raw.isEmpty == false)
    }
}
