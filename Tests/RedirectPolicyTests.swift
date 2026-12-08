import Foundation
import Testing

@testable import MinorREST

struct RedirectPolicyTests {
    @Test(arguments: [
        ("https://a.cz/x", "https://a.cz/y", true), ("https://a.cz", "https://a.cz:443/y", true),
        ("http://a.cz/x", "https://a.cz/x", true), ("https://a.cz", "http://a.cz", false),
        ("https://a.cz", "https://b.cz", false), ("http://a.cz:8000", "http://a.cz:9000", false)
    ])
    func redirectTrust(from: String, to: String, trusted: Bool) {
        #expect(RedirectPolicy.isTrusted(from: URL(string: from), to: URL(string: to)) == trusted)
    }

    @Test func apiKeyHeaderIsMarkedSensitive() async throws {
        var request = Request()
        request.method = "GET"
        request.url = "http://h"
        request.auth = Auth(type: AuthType.apiKey, apiKey: APIKeyAuth(key: "X-My-Key", value: "v", location: "header"))
        let prepared = try await Prepare.prepare(PrepareInput(request: request))
        #expect(prepared.request.sensitiveHeaders.contains("X-My-Key"))
    }
}
