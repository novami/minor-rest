import Foundation
import Testing

@testable import MinorREST

struct MaskTests {
    @Test func maskCoversEncodedSecrets() {
        let mask = Mask(secrets: ["a+b/c="])
        let url = "http://h/?t=" + URLBuilder.encodeQueryComponent("a+b/c=") + "&f=" + Payload.formEscape("a+b/c=")
        #expect(mask.text(url) == "http://h/?t=***&f=***")
    }
}

struct StorageSafetyTests {
    @Test(arguments: ["../../etc", "a/b", "..", ".", "", "a\\b"])
    func responsesDirNameHasNoTraversal(_ id: String) {
        let name = Responses.safeName(id)
        #expect(!name.contains("/") && !name.contains("\\") && name != "." && name != ".." && !name.isEmpty)
    }

    @Test func removedSensitiveHeaderLeavesNoKeychainItem() throws {
        let store = MemorySecrets(["req/1/header.1": "old"])
        let old = [KeyValue(name: "X-A", value: "1"), KeyValue(name: "Authorization", value: "{{keychain}}")]
        let new = [KeyValue(name: "Authorization", value: "{{keychain}}")]
        try RequestSecrets.deleteRemovedHeaders(owner: "req/1", old: old, new: new, secrets: store)
        #expect(store.all.isEmpty)
    }
}
