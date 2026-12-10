import XCTest

@testable import MinorREST

@MainActor
final class ProjectsStoreTests: XCTestCase {
    func testRestoreKeepsUnreadableProjectAndDropsDeletedOne() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let broken = dir.appending(path: "broken")
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let workspace = WorkspaceStore(directory: dir)
        workspace.update { $0.projects = [broken.path, dir.appending(path: "deleted").path] }
        await ProjectsStore(workspace: workspace, toasts: ToastCenter()).restore()

        XCTAssertEqual(workspace.ws.projects, [broken.path])
    }
}
