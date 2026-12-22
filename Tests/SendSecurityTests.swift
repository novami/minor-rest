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
        request.auth = Auth(type: AuthType.bearer, bearer: BearerAuth(token: "s3cr3t"))
        try project.saveRequest(node.rel, request)

        project.secrets = MemorySecrets(["req/\(request.id)/bearer.token": "s3cr3t"])
        project.migrateSecrets(claimLegacy: known)

        #expect(try project.loadRequest(node.rel).auth.bearer?.token == (known ? "s3cr3t" : ""))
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
}
