import AppKit

/// Soubory mimo projekt se odešlou jen po potvrzení (cizí projekt by jinak mohl odeslat cokoli z disku).
/// Potvrzení se pamatuje per projekt a cesta.
@MainActor
enum FileAccess {
    private static let key = "files.approved"

    private static var approved: Set<String> { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }

    static func approve(_ paths: [String], projectID: String) {
        let added = paths.map { "\(projectID)|\($0)" }
        UserDefaults.standard.set(approved.union(added).sorted(), forKey: key)
    }

    static func confirm(_ request: PreparedRequest, projectID: String) -> Bool {
        let known = approved
        let unknown = Payload.externalFiles(request.body, baseDir: request.baseDir)
            .filter { !known.contains("\(projectID)|\($0)") }
        guard !unknown.isEmpty else { return true }
        let alert = NSAlert()
        alert.messageText = t("files.externalTitle")
        alert.informativeText = t("files.externalMessage", ["files": unknown.joined(separator: "\n")])
        alert.addButton(withTitle: t("common.cancel"))
        alert.addButton(withTitle: t("files.externalSend"))
        guard alert.runModal() == .alertSecondButtonReturn else { return false }
        approve(unknown, projectID: projectID)
        return true
    }
}
