import Foundation

/// Citlivé hodnoty requestů (hesla, tokeny, API klíče, Authorization/Cookie) žijí v Keychainu.
/// V YAML zůstává jen `{{keychain}}`; účet = `<vlastník>/<pole>`, vlastník `<projectId>/req/<id>`,
/// `<projectId>/folder/<id>` nebo `proj/<id>`.
/// Tajné proměnné mají pole `var.<název>`.
nonisolated enum RequestSecrets {
    static let marker = "{{keychain}}"
    private static let sensitiveHeaders: Set<String> = ["authorization", "proxy-authorization", "cookie"]

    /// Literál = neprázdná hodnota bez proměnných; ty zůstávají v YAML.
    static func isLiteral(_ value: String) -> Bool { !value.isEmpty && !value.contains("{{") }

    /// Projde všechna citlivá pole (název pole, hodnota).
    fileprivate static func visit(
        _ auth: inout Auth, _ headers: inout [KeyValue], _ vars: inout [Var],
        _ body: (String, inout String) throws -> Void
    )
        rethrows {
        if var basic = auth.basic {
            try body("basic.password", &basic.password)
            auth.basic = basic
        }
        if var bearer = auth.bearer {
            try body("bearer.token", &bearer.token)
            auth.bearer = bearer
        }
        if var apiKey = auth.apiKey {
            try body("apikey.value", &apiKey.value)
            auth.apiKey = apiKey
        }
        if var oauth2 = auth.oauth2 {
            try body("oauth2.clientSecret", &oauth2.clientSecret)
            try body("oauth2.password", &oauth2.password)
            auth.oauth2 = oauth2
        }
        for i in headers.indices where sensitiveHeaders.contains(headers[i].name.lowercased()) {
            try body("header.\(i)", &headers[i].value)
        }
        for i in vars.indices where vars[i].secret && !vars[i].name.isEmpty {
            try body("var.\(vars[i].name)", &vars[i].value)
        }
    }

    /// Literály přesune do Keychainu a v YAML je nahradí značkou; ostatní pole smaže ze starých položek.
    static func store(
        owner: String, auth: inout Auth, headers: inout [KeyValue], vars: inout [Var], secrets: SecretStore
    ) throws {
        try visit(&auth, &headers, &vars) { slot, value in
            let account = "\(owner)/\(slot)"
            if isLiteral(value) {
                try secrets.set(account: account, value: value)
                value = marker
            } else if value != marker {
                try secrets.delete(account: account)
            }
        }
    }

    /// Nahradí značky hodnotami z Keychainu (chybějící položka = prázdná hodnota).
    static func fill(
        owner: String, auth: inout Auth, headers: inout [KeyValue], vars: inout [Var], secrets: SecretStore
    ) throws {
        try visit(&auth, &headers, &vars) { slot, value in
            if value == marker { value = try secrets.get(account: "\(owner)/\(slot)") ?? "" }
        }
    }

    /// Účet requestu a složky patří projektu: cizí projekt se stejným ID requestu cizí tajemství nedostane.
    static func owner(_ projectID: String, _ kind: String, _ id: String) -> String { "\(projectID)/\(kind)/\(id)" }

    /// Zkopíruje hodnoty ze starých účtů (bez ID projektu) do chybějících nových; staré nechá.
    static func claim(
        _ move: (from: String, to: String), auth: inout Auth, headers: inout [KeyValue], vars: inout [Var],
        secrets: SecretStore
    ) throws {
        try visit(&auth, &headers, &vars) { slot, value in
            guard value == marker, try secrets.get(account: "\(move.to)/\(slot)") == nil,
                let old = try secrets.get(account: "\(move.from)/\(slot)")
            else { return }
            try secrets.set(account: "\(move.to)/\(slot)", value: old)
        }
    }

    /// Smaže položky tajných proměnných, které v `new` nejsou.
    static func deleteRemovedVars(owner: String, old: [Var], new: [Var], secrets: SecretStore) throws {
        let keep = Set(new.filter(\.secret).map(\.name))
        for val in old where val.secret && !val.name.isEmpty && !keep.contains(val.name) {
            try secrets.delete(account: "\(owner)/var.\(val.name)")
        }
    }

    /// Smaže položky citlivých hlaviček, které po změně (přesun, smazání, přejmenování) už nemají své místo.
    static func deleteRemovedHeaders(owner: String, old: [KeyValue], new: [KeyValue], secrets: SecretStore) throws {
        func slots(_ rows: [KeyValue]) -> Set<Int> {
            Set(rows.indices.filter { sensitiveHeaders.contains(rows[$0].name.lowercased()) })
        }
        let keep = slots(new)
        for idx in slots(old).subtracting(keep) { try secrets.delete(account: "\(owner)/header.\(idx)") }
    }

    /// Smaže všechny položky vlastníka (po smazání requestu).
    static func deleteAll(owner: String, secrets: SecretStore) {
        let slots =
            ["basic.password", "bearer.token", "apikey.value", "oauth2.clientSecret", "oauth2.password"]
            + (0..<32).map { "header.\($0)" }
        for slot in slots { try? secrets.delete(account: "\(owner)/\(slot)") }
    }
}

nonisolated extension Request {
    /// Kopie s literály nahrazenými značkou; hodnoty zapíše do Keychainu.
    func storingSecrets(_ secrets: SecretStore, projectID: String) throws -> Request {
        var res = self
        try RequestSecrets.store(
            owner: RequestSecrets.owner(projectID, "req", id), auth: &res.auth, headers: &res.headers,
            vars: &res.vars, secrets: secrets)
        return res
    }

    func fillingSecrets(_ secrets: SecretStore, projectID: String) throws -> Request {
        var res = self
        try RequestSecrets.fill(
            owner: RequestSecrets.owner(projectID, "req", id), auth: &res.auth, headers: &res.headers,
            vars: &res.vars, secrets: secrets)
        return res
    }

    /// Zkopíruje tajemství ze starého účtu bez ID projektu.
    func claimingLegacySecrets(_ secrets: SecretStore, projectID: String) throws {
        var probe = self
        try RequestSecrets.claim(
            ("req/\(id)", RequestSecrets.owner(projectID, "req", id)), auth: &probe.auth,
            headers: &probe.headers, vars: &probe.vars, secrets: secrets)
    }
}

nonisolated extension ProjectConfig {
    func storingSecrets(_ secrets: SecretStore) throws -> ProjectConfig {
        var cur = self
        try RequestSecrets.store(
            owner: "proj/\(id)", auth: &cur.auth, headers: &cur.headers, vars: &cur.vars, secrets: secrets)
        return cur
    }

    func fillingSecrets(_ secrets: SecretStore) throws -> ProjectConfig {
        var cur = self
        try RequestSecrets.fill(
            owner: "proj/\(id)", auth: &cur.auth, headers: &cur.headers, vars: &cur.vars, secrets: secrets)
        return cur
    }
}

nonisolated extension FolderConfig {
    /// Složka dostane `id` až ve chvíli, kdy má co uložit do Keychainu.
    func storingSecrets(_ secrets: SecretStore, projectID: String) throws -> FolderConfig {
        var res = self
        if res.id.isEmpty {
            var needed = false
            var probe = self
            RequestSecrets.visit(&probe.auth, &probe.headers, &probe.vars) { _, value in
                needed = needed || RequestSecrets.isLiteral(value)
            }
            guard needed else { return self }
            res.id = ULID.make()
        }
        try RequestSecrets.store(
            owner: RequestSecrets.owner(projectID, "folder", res.id), auth: &res.auth, headers: &res.headers,
            vars: &res.vars, secrets: secrets)
        return res
    }

    func fillingSecrets(_ secrets: SecretStore, projectID: String) throws -> FolderConfig {
        guard !id.isEmpty else { return self }
        var res = self
        try RequestSecrets.fill(
            owner: RequestSecrets.owner(projectID, "folder", id), auth: &res.auth, headers: &res.headers,
            vars: &res.vars, secrets: secrets)
        return res
    }

    func claimingLegacySecrets(_ secrets: SecretStore, projectID: String) throws {
        guard !id.isEmpty else { return }
        var probe = self
        try RequestSecrets.claim(
            ("folder/\(id)", RequestSecrets.owner(projectID, "folder", id)), auth: &probe.auth,
            headers: &probe.headers, vars: &probe.vars, secrets: secrets)
    }
}
