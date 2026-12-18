import XCTest

@testable import MinorREST

@MainActor
final class ProjectsStoreTests: XCTestCase {
    func testRestoreKeepsUnreadableAndMissingProjectsUntilForgotten() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let broken = dir.appending(path: "broken")
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let workspace = WorkspaceStore(directory: dir)
        workspace.update { $0.projects = [broken.path, dir.appending(path: "deleted").path] }
        let store = ProjectsStore(workspace: workspace, toasts: ToastCenter())
        await store.restore()

        let missing = dir.appending(path: "deleted").path
        XCTAssertEqual(workspace.ws.projects, [broken.path, missing])
        XCTAssertEqual(store.unavailable, [broken.path, missing])

        await store.forget(missing)
        XCTAssertEqual(workspace.ws.projects, [broken.path])
    }
}
