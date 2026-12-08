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
