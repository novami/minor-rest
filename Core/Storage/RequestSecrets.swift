import Foundation

/// Citlivé hodnoty (hesla, tokeny, zamčené hlavičky) žijí v Keychainu.
/// V YAML zůstává jen `{{keychain}}`; účet = `<vlastník>/<pole>`, vlastník `<projectId>/req/<id>`,
/// `<projectId>/folder/<id>`, `<projectId>/<envId>`, `proj/<id>` nebo `global`.
/// Tajné proměnné mají pole `var.<název>`, hlavičky `header/<název>`.
nonisolated enum RequestSecrets {
    static let marker = "{{keychain}}"
    fileprivate static let sensitiveHeaders: Set<String> = ["authorization", "proxy-authorization", "cookie"]

    /// Literál = neprázdná hodnota bez proměnných; ty zůstávají v YAML.
    static func isLiteral(_ value: String) -> Bool { !value.isEmpty && !value.contains("{{") }

    private struct Field {
        var slot: String
        /// Dřívější pole hlavičky podle pořadí řádku.
        var legacy: String?
        var isLiteral: Bool
    }

    private struct HeaderSlot {
        var index: Int
        var slot: String
        var legacy: String?
    }

    /// Pole zamčených hlaviček (`#2` u opakovaného názvu); `legacy` měly jen hlavičky chráněné podle názvu.
    private static func headerSlots(_ headers: [KeyValue]) -> [HeaderSlot] {
        var seen: [String: Int] = [:]
        return headers.indices.compactMap { i in
            let name = headers[i].lowerName
            guard headers[i].isSecret, !name.isEmpty else { return nil }
            let count = (seen[name] ?? 0) + 1
            seen[name] = count
            return HeaderSlot(
                index: i, slot: "header/" + name + (count == 1 ? "" : "#\(count)"),
                legacy: sensitiveHeaders.contains(name) ? "header.\(i)" : nil)
        }
    }

    /// Projde všechna citlivá pole (pole, hodnota).
    private static func visit(
        _ auth: inout Auth, _ headers: inout [KeyValue], _ vars: inout [Var],
        _ body: (Field, inout String) throws -> Void
    )
        rethrows {
        func visit(_ slot: String, _ value: inout String) throws {
            try body(Field(slot: slot, isLiteral: isLiteral(value)), &value)
        }
        if var basic = auth.basic {
            try visit("basic.password", &basic.password)
            auth.basic = basic
        }
        if var bearer = auth.bearer {
            try visit("bearer.token", &bearer.token)
            auth.bearer = bearer
        }
        if var apiKey = auth.apiKey {
            try visit("apikey.value", &apiKey.value)
            auth.apiKey = apiKey
        }
        if var oauth2 = auth.oauth2 {
            try visit("oauth2.clientSecret", &oauth2.clientSecret)
            try visit("oauth2.password", &oauth2.password)
            auth.oauth2 = oauth2
        }
        for hdr in headerSlots(headers) {
            let field = Field(slot: hdr.slot, legacy: hdr.legacy, isLiteral: headers[hdr.index].hasLiteralSecret)
            try body(field, &headers[hdr.index].value)
        }
        for i in vars.indices where vars[i].secret && !vars[i].name.isEmpty {
            try visit("var.\(vars[i].name)", &vars[i].value)
        }
    }

    static func hasLiteral(auth: Auth, headers: [KeyValue], vars: [Var]) -> Bool {
        var (auth, headers, vars) = (auth, headers, vars)
        var found = false
        visit(&auth, &headers, &vars) { field, _ in found = found || field.isLiteral }
        return found
    }

    /// Pole, která mají v YAML značku (pro `Cleanup.delete`).
    static func markedSlots(auth: Auth = Auth(), headers: [KeyValue], vars: [Var] = []) -> Set<String> {
        var (auth, headers, vars) = (auth, headers, vars)
        var out: Set<String> = []
        visit(&auth, &headers, &vars) { field, value in
            if value == marker { out.insert(field.slot) }
        }
        return out
    }

    /// Co s poli bez literálu.
    enum Cleanup {
        /// Převod souborů při otevření: v Keychainu se nic nemaže (stovky zbytečných volání).
        case keep
        /// Uložení: položka se smaže. Prázdné pole ze `slots` (značka v původním YAML), jehož hodnota v tomto
        /// Keychainu není, značku podrží, jinak by ji uložení na jiném Macu ztratilo všem.
        case delete(slots: Set<String>)
    }

    /// Literály přesune do Keychainu a v YAML je nahradí značkou.
    static func store(
        owner: String, auth: inout Auth, headers: inout [KeyValue], vars: inout [Var], secrets: SecretStore,
        cleanup: Cleanup = .delete(slots: [])
    ) throws {
        try visit(&auth, &headers, &vars) { field, value in
            if value == marker { return }
            let account = "\(owner)/\(field.slot)"
            if !field.isLiteral {
                guard case .delete(let marked) = cleanup else { return }
                if value.isEmpty, marked.contains(field.slot), try secrets.get(account: account) == nil,
                    try field.legacy.flatMap({ try secrets.get(account: "\(owner)/\($0)") }) == nil {
                    value = marker
                    return
                }
            }
            if field.isLiteral {
                try secrets.set(account: account, value: value)
                value = marker
            } else {
                try secrets.delete(account: account)
            }
            if let legacy = field.legacy { try secrets.delete(account: "\(owner)/\(legacy)") }
        }
    }

    /// Nahradí značky hodnotami z Keychainu (chybějící položka = prázdná hodnota).
    static func fill(
        owner: String, auth: inout Auth, headers: inout [KeyValue], vars: inout [Var], secrets: SecretStore
    ) throws {
        try visit(&auth, &headers, &vars) { field, value in
            guard value == marker else { return }
            value =
                try secrets.get(account: "\(owner)/\(field.slot)")
                ?? field.legacy.flatMap { try secrets.get(account: "\(owner)/\($0)") } ?? ""
        }
    }

    /// Jen hlavičky (prostředí a globální, jejich proměnné ukládá `SecretStore.sync`).
    static func storeHeaders(owner: String, _ headers: inout [KeyValue], old: [KeyValue], secrets: SecretStore)
        throws {
        var (auth, vars) = (Auth(), [Var]())
        try store(
            owner: owner, auth: &auth, headers: &headers, vars: &vars, secrets: secrets,
            cleanup: .delete(slots: markedSlots(headers: old)))
    }

    static func fillHeaders(owner: String, _ headers: [KeyValue], secrets: SecretStore) throws -> [KeyValue] {
        var (auth, vars, headers) = (Auth(), [Var](), headers)
        try fill(owner: owner, auth: &auth, headers: &headers, vars: &vars, secrets: secrets)
        return headers
    }

    /// Účet requestu a složky patří projektu: cizí projekt se stejným ID requestu cizí tajemství nedostane.
    static func owner(_ projectID: String, _ kind: String, _ id: String) -> String { "\(projectID)/\(kind)/\(id)" }

    /// Zkopíruje hodnoty ze starých účtů (bez ID projektu) do chybějících nových; staré nechá.
    static func claim(
        _ move: (from: String, to: String), auth: inout Auth, headers: inout [KeyValue], vars: inout [Var],
        secrets: SecretStore
    ) throws {
        try visit(&auth, &headers, &vars) { field, value in
            let slot = field.legacy ?? field.slot  // staré účty znají jen dřívější pole hlaviček
            guard value == marker, try secrets.get(account: "\(move.to)/\(field.slot)") == nil,
                try secrets.get(account: "\(move.to)/\(slot)") == nil,
                let old = try secrets.get(account: "\(move.from)/\(slot)")
            else { return }
            try secrets.set(account: "\(move.to)/\(field.slot)", value: old)
        }
    }

    /// Smaže položky tajných proměnných, které v `new` nejsou.
    static func deleteRemovedVars(owner: String, old: [Var], new: [Var], secrets: SecretStore) throws {
        let keep = Set(new.filter(\.secret).map(\.name))
        for val in old where val.secret && !val.name.isEmpty && !keep.contains(val.name) {
            try secrets.delete(account: "\(owner)/var.\(val.name)")
        }
    }

    /// Smaže položky zamčených hlaviček, které po změně (smazání, přejmenování, odemčení) už neexistují,
    /// a dřívější pole podle pořadí, jakmile má hodnotu pole podle názvu.
    static func deleteRemovedHeaders(owner: String, old: [KeyValue], new: [KeyValue], secrets: SecretStore) throws {
        let kept = headerSlots(new)
        for hdr in headerSlots(old) {
            if !kept.contains(where: { $0.slot == hdr.slot }) {
                try secrets.delete(account: "\(owner)/\(hdr.slot)")
            }
            let moved = !kept.contains { $0.slot == hdr.slot && $0.legacy == hdr.legacy }
            if let legacy = hdr.legacy, try moved || secrets.get(account: "\(owner)/\(hdr.slot)") != nil {
                try secrets.delete(account: "\(owner)/\(legacy)")
            }
        }
    }

    /// Smaže tokeny, které se z Auth přesunuly do hlavičky.
    static func deleteMovedAuth(owner: String, old: Auth, new: Auth, secrets: SecretStore) throws {
        if old.bearer != nil && new.bearer == nil { try secrets.delete(account: "\(owner)/bearer.token") }
        if old.apiKey != nil && new.apiKey == nil { try secrets.delete(account: "\(owner)/apikey.value") }
    }
}

nonisolated extension KeyValue {
    var lowerName: String { name.trimmingCharacters(in: .whitespaces).lowercased() }

    /// Hlavička chráněná vždy podle názvu (`Authorization`, `Cookie`…).
    var isSensitiveName: Bool { RequestSecrets.sensitiveHeaders.contains(lowerName) }

    /// Zamčená hlavička (zámečkem nebo podle názvu).
    var isSecret: Bool { secret || isSensitiveName }

    /// Hodnota bez schématu (`Bearer `, `Basic `…).
    static func withoutScheme(_ value: String) -> String {
        value.replacingOccurrences(
            of: #"^\s*(bearer|basic|token|apikey|digest)\s+"#, with: "",
            options: [.regularExpression, .caseInsensitive])
    }

    /// Hodnota obsahuje něco víc než proměnné a schéma, tedy patří do Keychainu.
    var hasLiteralSecret: Bool { AuthApply.isLiteral(Self.withoutScheme(value + " ")) }
}

nonisolated extension Request {
    /// Kopie s literály nahrazenými značkou; hodnoty zapíše do Keychainu.
    func storingSecrets(
        _ secrets: SecretStore, projectID: String, cleanup: RequestSecrets.Cleanup = .delete(slots: [])
    ) throws -> Request {
        var res = self
        try RequestSecrets.store(
            owner: RequestSecrets.owner(projectID, "req", id), auth: &res.auth, headers: &res.headers,
            vars: &res.vars, secrets: secrets, cleanup: cleanup)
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
    func storingSecrets(_ secrets: SecretStore, cleanup: RequestSecrets.Cleanup = .delete(slots: [])
    ) throws -> ProjectConfig {
        var cur = self
        try RequestSecrets.store(
            owner: "proj/\(id)", auth: &cur.auth, headers: &cur.headers, vars: &cur.vars, secrets: secrets,
            cleanup: cleanup)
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
    func storingSecrets(
        _ secrets: SecretStore, projectID: String, cleanup: RequestSecrets.Cleanup = .delete(slots: [])
    ) throws -> FolderConfig {
        var res = self
        if res.id.isEmpty {
            guard RequestSecrets.hasLiteral(auth: auth, headers: headers, vars: vars) else { return self }
            res.id = ULID.make()
        }
        try RequestSecrets.store(
            owner: RequestSecrets.owner(projectID, "folder", res.id), auth: &res.auth, headers: &res.headers,
            vars: &res.vars, secrets: secrets, cleanup: cleanup)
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
