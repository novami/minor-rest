import XCTest

@testable import MinorREST

@MainActor
final class ProjectsStoreTests: XCTestCase {
    override func setUp() async throws {
        let keys = ["projects.paths", "secrets.legacyProjects"]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        addTeardownBlock { @MainActor in
            for (key, value) in zip(keys, saved) { UserDefaults.standard.set(value, forKey: key) }
        }
    }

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

    func testFailedMoveReturnsFolderAndKeepsProjectListed() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let target = dir.appending(path: "target")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let workspace = WorkspaceStore(directory: dir)
        let store = ProjectsStore(workspace: workspace, toasts: ToastCenter())
        let created = await store.create(name: "moved", in: dir)
        XCTAssertTrue(created)
        let info = try XCTUnwrap(store.active)
        let config = URL(fileURLWithPath: info.path).appending(path: ProjectFormat.projectFile)
        try Data("id: [".utf8).write(to: config)

        let moved = await store.move(info.id, toParent: target)
        XCTAssertFalse(moved)
        XCTAssertTrue(FileManager.default.fileExists(atPath: config.path))
        XCTAssertEqual(workspace.ws.projects, [info.path])
        XCTAssertEqual(store.unavailable, [info.path])
    }

    func testRelocateRefusesDifferentProjectAndReopenedProjectIsListedOnce() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let workspace = WorkspaceStore(directory: dir)
        let first = ProjectsStore(workspace: workspace, toasts: ToastCenter())
        let created = await first.create(name: "lost", in: dir)
        XCTAssertTrue(created)
        let lost = URL(fileURLWithPath: try XCTUnwrap(first.active).path)
        let away = dir.appending(path: "away")
        try FileManager.default.moveItem(at: lost, to: away)
        let other = try Project.create(name: "other", in: dir)

        let store = ProjectsStore(workspace: workspace, toasts: ToastCenter())
        await store.restore()
        await store.relocate(lost.path, to: other.root)
        XCTAssertEqual(store.unavailable, [lost.path])
        XCTAssertTrue(store.list.isEmpty)

        try FileManager.default.moveItem(at: away, to: lost)
        let adopted = await store.adopt(lost)
        XCTAssertTrue(adopted)
        XCTAssertEqual(store.unavailable, [])
        XCTAssertEqual(workspace.ws.projects, [lost.path])
    }
}
