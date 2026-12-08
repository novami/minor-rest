import Foundation
import Testing

@testable import MinorREST

struct ExternalFilesTests {
    @Test func onlyFilesOutsideTheProjectAreReported() {
        let dir = FileManager.default.temporaryDirectory.appending(path: "minorrest-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var body = Body()
        body.type = BodyType.binary
        body.binaryPath = "data.bin"
        #expect(Payload.externalFiles(body, baseDir: dir.path).isEmpty)
        body.binaryPath = "../outside.bin"
        #expect(Payload.externalFiles(body, baseDir: dir.path).count == 1)
        body.binaryPath = "/etc/hosts"
        #expect(Payload.externalFiles(body, baseDir: dir.path).count == 1)
    }
}
