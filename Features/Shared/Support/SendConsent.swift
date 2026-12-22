import AppKit

/// Potvrzení při odeslání, které by jinak řídil jen YAML projektu nebo cizí server.
@MainActor
enum SendConsent {
    private static let tlsKey = "tls.approved"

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

    /// Redirect na jinou adresu, který by tam znovu poslal tělo requestu (nepamatuje se).
    static func redirect(to url: URL) -> Bool {
        ask(
            "redirect.title", "redirect.message", ["url": "\(url.scheme ?? "")://\(url.host() ?? "")"],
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
