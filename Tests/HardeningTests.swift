import Foundation
import Testing

@testable import MinorREST

struct HardeningTests {
    @Test(arguments: ["../../x", "a/b", "oauth", "Global"])
    func rejectsUnsafeProjectID(_ id: String) {
        #expect(!Project.isSafeID(id))
        #expect(Project.isSafeID(ULID.make()))
    }

    @Test func oauthTokenIsBoundToProject() {
        let key = { (id: String) in OAuthParams(OAuth2Auth(), projectID: id) { $0 }.cacheKey }
        #expect(key("a") != key("b"))
        #expect(key("a") == key("a"))
    }

    @Test func curlQuotesUnusualMethod() {
        let req = PreparedRequest(method: "GET;ID", url: "https://example.com", headers: [], body: Body())
        #expect(Export.curl(req, multiline: false).hasPrefix("curl -X 'GET;ID' "))
    }

    @Test func dropsTopLevelDomainCookie() throws {
        let url = try #require(URL(string: "https://api.example.com"))
        let got = SetCookie.parse(["a=1; Domain=com", "b=2; Domain=example.com"], for: url)
        #expect(got.map(\.name) == ["b"])
    }
}
