import Foundation
import Testing

@testable import MinorREST

struct ImportFixTests {
    @Test(arguments: ["a: b", "x\ny", "#c", "[d]", "yes"])
    func mapKeyFromForeignDataSurvivesRoundTrip(key: String) throws {
        let node = YNode.map([YEntry(key: key, value: .string("v"))])
        let tree = try #require(try YamlParser.parse(YAMLWriter.document(node)))
        #expect(tree[key]?.string == "v")
    }

    @Test func jsonSurrogatePairIsOneCharacter() throws {
        let tree = try #require(try YamlParser.parse(#"{"a": "\ud83d\ude00"}"#))
        #expect(tree["a"]?.string == "😀")
    }

    @Test func curlKeepsBothQueriesAndIgnoresBadTimeout() throws {
        let (request, _) = try CurlImport.parse(
            "curl -G --retry-delay 2 -m inf 'http://x.test/p?a=1' -d b=2 -H $'X-A: \\ud83d\\ude00'\r\n")
        #expect(request.url == "http://x.test/p")
        #expect(request.params.query.map(\.name) == ["a", "b"])
        #expect(request.headers.first?.value == "😀")
        #expect(request.settings.timeoutMs == nil)
    }

    @Test func negativeRefIndexIsIgnoredAndPostmanSecretStaysSecret() throws {
        _ = try OpenAPIImport.parse(
            ##"{"openapi": "3.0.0", "x": [1], "paths": {"/a": {"$ref": "#/x/-1"}}}"##)
        let spec = try OpenAPIImport.parse(
            #"{"info": {"name": "c", "_postman_id": "1"}, "item": [], "variable": [{"key": "k", "type": "secret"}]}"#)
        #expect(spec.varValues.first?.secret == true)
    }
}
