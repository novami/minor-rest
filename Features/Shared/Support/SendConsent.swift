import AppKit

/// Potvrzení při odeslání, které by jinak řídil jen YAML projektu nebo cizí server.
@MainActor
enum SendConsent {
    private static let tlsKey = "tls.approved"
    private static let globalsKey = "globals.approved"

    /// Vypnuté ověření certifikátu z YAML projektu; souhlas se pamatuje per projekt a host.
    static func insecure(host: String, projectID: String) -> Bool {
        let entry = "\(projectID)|\(host)"
        var approved = Set(UserDefaults.standard.stringArray(forKey: tlsKey) ?? [])
        if approved.contains(entry) { return true }
        guard ask("tls.title", "tls.message", ["host": host], confirm: "tls.send") else { return false }
        approved.insert(entry)
        UserDefaults.standard.set(approved.sorted(), forKey: tlsKey)
        return true
    }

    /// Globální tajné proměnné smí projekt poslat na nový host jen po souhlasu (pamatuje se per proměnná).
    static func globals(_ names: [String], host: String, projectID: String) -> Bool {
        let approved = Set(UserDefaults.standard.stringArray(forKey: globalsKey) ?? [])
        let entries = Set(names.map { "\(projectID)|\(host)|\($0)" })
        if entries.isSubset(of: approved) { return true }
        let args = ["host": host, "names": names.joined(separator: ", ")]
        guard ask("globals.title", "globals.message", args, confirm: "globals.send") else { return false }
        UserDefaults.standard.set(approved.union(entries).sorted(), forKey: globalsKey)
        return true
    }

    /// Redirect na jinou adresu, který by tam znovu poslal tělo requestu (nepamatuje se).
    static func redirect(to url: URL) -> Bool {
        let port = url.port.map { ":\($0)" } ?? ""
        return ask(
            "redirect.title", "redirect.message", ["url": "\(url.scheme ?? "")://\(url.host() ?? "")\(port)"],
            confirm: "redirect.send")
    }

    private static func ask(_ title: String, _ message: String, _ args: [String: String], confirm: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = t(title)
        alert.informativeText = t(message, args)
        alert.addButton(withTitle: t("common.cancel"))
        alert.addButton(withTitle: t(confirm)).hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }
}
