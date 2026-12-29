import Foundation

/// Dědění a použití autorizace (PLAN kap. 5). OAuth2 přibude ve F7/2–3.
nonisolated enum AuthApply {
    /// Zdroj auth pro UI a `Prepared.authSource`.
    static let sourceRequest = "request", sourceProject = "project", folderPrefix = "folder:"

    /// Platná auth: request → složky (nejbližší první) → projekt, první ne-`inherit` vyhrává;
    /// prázdný typ = `inherit`, projekt s `inherit` = `none`. Vrací i zdroj (`request`, `folder:<rel>`, `project`).
    static func effective(_ auth: Auth, folders: [PrepareFolder], project: Auth) -> (auth: Auth, source: String) {
        if !isInherit(auth) { return (auth, sourceRequest) }
        for fn in folders.reversed() where !isInherit(fn.config.auth) {
            return (fn.config.auth, folderPrefix + fn.rel)
        }
        return (isInherit(project) ? Auth(type: AuthType.none) : project, sourceProject)
    }

    static func isInherit(_ arg: Auth) -> Bool { arg.type.isEmpty || arg.type == AuthType.inherit }

    /// Hodnota zapsaná přímo (ne jen přes `{{…}}`) – v UI varování u hesla, tokenu a hodnoty API klíče.
    static func isLiteral(_ str: String) -> Bool {
        let txt = str.trimmingCharacters(in: .whitespaces)
        guard !txt.isEmpty else { return false }
        let rest = txt.replacingOccurrences(of: #"\{\{[^{}]*\}\}"#, with: "", options: .regularExpression)
        return !rest.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Přidá auth do hlaviček (vyhodnotí proměnné); API klíč v query vrátí jako `query` (připojí volající).
    /// Hlavička `Authorization` téže nebo bližší úrovně (vzdálenější odebral `HeaderMerge.dropOverridden`)
    /// nebo zapnutý query parametr se stejným názvem (`queryNames`) má přednost.
    /// `secrets` = hodnoty k maskování (API klíč).
    static func apply(
        _ auth: Auth, headers: inout [KeyValue], queryNames: Set<String>,
        _ resVal: Resolver
    ) throws -> (query: KeyValue?, secrets: [String]) {
        func res(_ str: String) throws -> String { try resVal.resolve(str).value }
        func hasHeader(_ name: String) -> Bool {
            headers.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        }
        switch auth.type {
        case AuthType.basic:
            let buf = auth.basic ?? BasicAuth()
            let user = try res(buf.username)
            let pass = try res(buf.password)
            guard !(user.isEmpty && pass.isEmpty), !hasHeader("Authorization") else { return (nil, []) }
            headers.append(
                KeyValue(name: "Authorization", value: "Basic " + Data((user + ":" + pass).utf8).base64EncodedString()))
        case AuthType.apiKey:
            // Klíč v hlavičce převedl `Auth.moveTokens`, tady zbývá jen query.
            let keyVal = auth.apiKey ?? APIKeyAuth()
            let key = try res(keyVal.key).trimmingCharacters(in: .whitespaces)
            let value = try res(keyVal.value)
            guard !key.isEmpty, !queryNames.contains(key) else { return (nil, []) }
            return (KeyValue(name: key, value: value), value.isEmpty ? [] : [value])
        default:
            break
        }
        return (nil, [])
    }

    /// OAuth2: token z cache / refresh / nový; přidá ho jako hlavičku (`headerPrefix`) nebo query `access_token`.
    /// Ručně zadaná `Authorization` či query `access_token` má přednost (token se ani nezískává).
    static func applyOAuth(
        _ arg: OAuth2Auth, context: OAuthContext,
        headers: inout [KeyValue], queryNames: Set<String>,
        _ resVal: Resolver
    ) async throws -> (query: KeyValue?, secrets: [String]) {
        let (client, options) = (context.client, context.options)
        let par = try OAuthParams(arg, projectID: context.projectID) { try resVal.resolve($0).value }
        guard !par.tokenURL.isEmpty else { return (nil, []) }
        let inHeader = par.tokenPlacement == "header"
        if inHeader {
            guard !headers.contains(where: { $0.name.caseInsensitiveCompare("Authorization") == .orderedSame })
            else { return (nil, []) }
        } else if queryNames.contains("access_token") {
            return (nil, [])
        }
        let token = try await client.accessToken(par, options: options)
        if inHeader {
            headers.append(KeyValue(name: "Authorization", value: par.headerPrefix + " " + token))
            return (nil, [token])
        }
        return (KeyValue(name: "access_token", value: token), [token])
    }
}

/// Klient OAuth2 a nastavení HTTP pro získání tokenu.
nonisolated struct OAuthContext {
    let client: OAuthClient
    let options: HTTPEngine.Options
    let projectID: String
}

nonisolated extension Auth {
    /// Bearer a API klíč v hlavičce jsou obyčejné hlavičky: přesune je do `headers` jako zamčený řádek.
    /// Auth pak je `none`, aby se dál nedědilo přihlášení vzdálenější úrovně. Zapnutý řádek stejného názvu
    /// má přednost, chybějící token dá vypnutý řádek. API klíč v query zůstává, parametry se nedědí.
    mutating func moveTokens(to headers: inout [KeyValue]) {
        let row: KeyValue
        switch type {
        case AuthType.bearer:
            let prefix = bearer?.prefix.trimmingCharacters(in: .whitespaces) ?? ""
            let token = bearer?.token ?? ""
            row = KeyValue(
                name: "Authorization", value: (prefix.isEmpty ? "Bearer" : prefix) + " " + token,
                enabled: !token.isEmpty, secret: true)
        case AuthType.apiKey where apiKey?.location != "query":
            row = KeyValue(name: apiKey?.key ?? "", value: apiKey?.value ?? "", secret: true)
        default:
            return
        }
        let present = headers.contains { ($0.enabled || !row.enabled) && $0.lowerName == row.lowerName }
        if !row.lowerName.isEmpty, !present { headers.append(row) }
        (type, bearer, apiKey) = (AuthType.none, nil, nil)
    }
}
