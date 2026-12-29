import Foundation

/// Konfigurace jedné nadřazené složky requestu.
nonisolated struct PrepareFolder: Sendable, Equatable {
    var rel: String
    var config: FolderConfig
}

/// Vše, co odeslání potřebuje (načte volající).
nonisolated struct PrepareInput: Sendable {
    var request: Request
    var project: ProjectConfig
    /// Od kořene k nejbližší složce.
    var folders: [PrepareFolder]
    var runtime: [Var]
    var environment: [Var]
    var globals: [Var]
    var environmentHeaders: [KeyValue] = []
    var globalHeaders: [KeyValue] = []
    /// Globální výchozí nastavení.
    var defaults: HTTPSettings
    var baseDir: String
    var userAgent: String
    /// OAuth2 klient; bez něj se OAuth2 auth nepřidá.
    var oauth: OAuthClient?
    /// Potvrzení vypnutého ověření TLS pro host; bez něj zůstane ověření z YAML projektu zapnuté.
    var allowInsecure: (@Sendable (String) async -> Bool)?
    /// Request se jen exportuje (cURL): na cílový host se nic neposílá, potvrzuje se jen token endpoint.
    var exportOnly = false
    /// Potvrzení, že globální tajné proměnné (sdílené všemi projekty) smí na host; bez něj se nekontroluje.
    var allowGlobals: (@Sendable (_ host: String, _ names: [String]) async -> Bool)?

    init(
        request: Request, project: ProjectConfig = ProjectConfig(), folders: [PrepareFolder] = [],
        runtime: [Var] = [], environment: [Var] = [], globals: [Var] = [],
        defaults: HTTPSettings = .builtin, baseDir: String = "", userAgent: String = "",
        oauth: OAuthClient? = nil, allowInsecure: (@Sendable (String) async -> Bool)? = nil
    ) {
        self.request = request
        self.project = project
        self.folders = folders
        self.runtime = runtime
        self.environment = environment
        self.globals = globals
        self.defaults = defaults
        self.baseDir = baseDir
        self.userAgent = userAgent
        self.oauth = oauth
        self.allowInsecure = allowInsecure
    }
}

nonisolated extension PrepareInput {
    /// Bearer a API klíč na všech úrovních převedené na hlavičky.
    func movingTokens() -> PrepareInput {
        var out = self
        out.request.auth.moveTokens(to: &out.request.headers)
        out.project.auth.moveTokens(to: &out.project.headers)
        out.folders = folders.map { folder in
            var config = folder.config
            config.auth.moveTokens(to: &config.headers)
            return PrepareFolder(rel: folder.rel, config: config)
        }
        return out
    }
}

/// Request připravený pro `HTTPEngine`.
nonisolated struct Prepared: Sendable, Equatable {
    var request: PreparedRequest
    var options: HTTPEngine.Options
    var unresolved: [String]
    /// Odkud je auth: `request`, `folder:<rel>`, `project` (`AuthApply.effective`).
    var authSource: String
    /// Hodnoty tajných proměnných (maskování historie a uložených odpovědí).
    var secrets: [String] = []
}

nonisolated enum Prepare {
    /// Automatické hlavičky, které lze vypnout řádkem se stejným názvem a `enabled: false`.
    static let autoHeaders = ["User-Agent", "Accept", "Content-Type"]

    /// Vyhodnotí proměnné, složí hlavičky (`HeaderMerge`) a nastavení (request → projekt → výchozí).
    /// Auth se zdědí (`AuthApply.effective`) a přidá za hlavičky. `async` kvůli OAuth (F7/2).
    static func prepare(_ source: PrepareInput) async throws -> Prepared {
        let input = source.movingTokens()
        let sc = scopes(input)
        let resVal = Resolver(scopes: sc)
        let req = input.request
        var url = try URLBuilder.build(req.url, path: req.params.path, query: req.params.query, resolver: resVal)

        let merged = try HeaderMerge.merge(HeaderMerge.levels(input)) { try resVal.resolve($0).value }
        let body = try resolveBody(req.body, resVal)

        let auth = AuthApply.effective(req.auth, folders: input.folders, project: input.project.auth)
        var rows = HeaderMerge.dropOverridden(merged.rows, by: auth, folders: input.folders)
        var headers = rows.map(\.row)
        let queryNames = Set(try req.params.query.filter(\.enabled).map { try resVal.resolve($0.name).value })
        let str = req.settings.over(input.project.settings).over(input.defaults)
        var options = HTTPEngine.Options(str, userAgent: input.userAgent)
        // Potvrdit dřív, než OAuth pošle tajemství na token endpoint.
        let oauth2 = auth.auth.type == AuthType.oauth2 && input.oauth != nil ? auth.auth.oauth2 ?? OAuth2Auth() : nil
        let tokenURL = try oauth2.map {
            try OAuthParams($0, projectID: input.project.id) { try resVal.resolve($0).value }.tokenURL
        }
        let targets = [input.exportOnly ? nil : url, tokenURL].compactMap(\.self)
        try await restrictInsecure(&options, input, urls: targets)
        // OAuth posílá tajemství už při získání tokenu, ostatní auth se vyhodnotí bez sítě.
        if oauth2 != nil { try await confirmGlobals(resVal, input, urls: targets) }
        let applied: (query: KeyValue?, secrets: [String])
        if let oauth2, let client = input.oauth {
            applied = try await AuthApply.applyOAuth(
                oauth2,
                context: OAuthContext(client: client, options: options, projectID: input.project.id),
                headers: &headers, queryNames: queryNames, resVal)
        } else {
            applied = try AuthApply.apply(auth.auth, headers: &headers, queryNames: queryNames, resVal)
            try await confirmGlobals(resVal, input, urls: targets)
        }
        // Nevyplněná auth (nebo token v query) nic nepřidala, zděděná hlavička Authorization tedy platí dál.
        if auth.auth.type != AuthType.none, !headers.contains(where: { $0.lowerName == "authorization" }) {
            rows = merged.rows
            headers = rows.map(\.row)
        }
        let globalNames = rows.filter { $0.source == .global && $0.row.isSecret && !$0.row.value.isEmpty }
            .map { $0.row.name + ":" }
        if !input.exportOnly { try await confirm(Set(globalNames), input, urls: [url]) }
        if let que = applied.query {
            url += (url.contains("?") ? "&" : "?") + URLBuilder.encodeQuery([que])
        }

        let secrets = sc.flatMap(\.vars).filter { $0.secret && !$0.value.isEmpty }.map(\.value) + applied.secrets
            + headerSecrets(rows)
        var request = PreparedRequest(
            method: req.method.trimmingCharacters(in: .whitespaces).uppercased(),
            url: url, headers: headers, body: body, baseDir: input.baseDir,
            noAuto: merged.noAuto)
        request.sensitiveHeaders = headers.filter { hdr in secrets.contains { hdr.value.contains($0) } }.map(\.name)
        return Prepared(
            request: request, options: options, unresolved: resVal.unresolved, authSource: auth.source,
            secrets: secrets)
    }

    /// Hodnoty zamčených hlaviček k maskování, i bez schématu (`Bearer `).
    private static func headerSecrets(_ rows: [MergedHeader]) -> [String] {
        rows.filter(\.row.isSecret).flatMap { [$0.row.value, KeyValue.withoutScheme($0.row.value)] }
            .filter { !$0.isEmpty && !$0.contains("{{") }
    }

    /// Ověření TLS vypnuté YAML projektu (ne uživatelem v Nastavení) platí jen pro potvrzené hosty.
    /// Odmítnutí = `CANCELED`.
    static func restrictInsecure(_ options: inout HTTPEngine.Options, _ input: PrepareInput, urls: [String])
        async throws {
        guard !options.verifyTLS, input.defaults.verifyTLS != false else { return }
        guard let allow = input.allowInsecure else {
            options.verifyTLS = true
            return
        }
        var approved: Set<String> = []
        for text in urls {
            guard let url = URL(string: text), url.scheme?.lowercased() != "http",
                let host = url.host()?.lowercased(), !approved.contains(host)
            else { continue }
            guard await allow(host) else { throw CoreError(.canceled) }
            approved.insert(host)
        }
        options.insecureHosts = approved
    }

    /// Cizí projekt může `{{název}}` globálního tajemství poslat kamkoli: nový host se potvrzuje.
    /// Odmítnutí = `CANCELED`.
    static func confirmGlobals(_ resVal: Resolver, _ input: PrepareInput, urls: [String]) async throws {
        try await confirm(resVal.usedGlobalSecrets, input, urls: urls)
    }

    private static func confirm(_ names: Set<String>, _ input: PrepareInput, urls: [String]) async throws {
        guard let allow = input.allowGlobals, !names.isEmpty else { return }
        let names = names.sorted()
        for host in Set(urls.map { URL(string: $0)?.host()?.lowercased() ?? $0 }).sorted() {
            guard await allow(host, names) else { throw CoreError(.canceled) }
        }
    }

    /// Potvrzení před ručním získáním tokenu (tlačítka v panelu OAuth2).
    static func confirmToken(_ arg: OAuth2Auth, _ input: PrepareInput) async throws {
        let resVal = Resolver(scopes: scopes(input))
        let par = try OAuthParams(arg, projectID: input.project.id) { try resVal.resolve($0).value }
        try await confirmGlobals(resVal, input, urls: [par.tokenURL])
    }

    /// Platné proměnné pro UI (zvýraznění, hover, „oko“). Tajné proměnné bez načtené hodnoty
    /// (seznamy bez Keychain) se ve vnořených hodnotách zobrazí jako `***`, ne jako prázdný text.
    static func explain(_ input: PrepareInput) -> [VarInfo] {
        let sc = scopes(input).map { scope in
            var scope = scope
            scope.vars = scope.vars.map { val in
                var val = val
                if val.secret && val.value.isEmpty { val.value = Resolver.masked }
                return val
            }
            return scope
        }
        return Resolver(scopes: sc).explain()
    }

    /// Vyhodnocená pole OAuth2 pro panel tokenu (stejné proměnné jako při odeslání).
    static func oauthParams(_ arg: OAuth2Auth, _ input: PrepareInput) throws -> OAuthParams {
        let resVal = Resolver(scopes: scopes(input))
        return try OAuthParams(arg, projectID: input.project.id) { try resVal.resolve($0).value }
    }

    static func scopes(_ i: PrepareInput) -> [VarScope] {
        var str = [VarScope(.runtime, vars: i.runtime), VarScope(.request, vars: i.request.vars)]
        str += i.folders.reversed().map { VarScope(.folder, ref: $0.rel, vars: $0.config.vars) }
        str += [
            VarScope(.environment, vars: i.environment), VarScope(.project, vars: i.project.vars),
            VarScope(.global, vars: i.globals)
        ]
        return str
    }

    static func resolveBody(_ buf: Body, _ resVal: Resolver) throws -> Body {
        func res(_ str: String) throws -> String { try resVal.resolve(str).value }
        var out = Body(type: buf.type.isEmpty ? BodyType.none : buf.type)
        switch out.type {
        case BodyType.form:
            for var kv in buf.form where kv.enabled {
                kv.name = try res(kv.name)
                kv.value = try res(kv.value)
                out.form.append(kv)
            }
        case BodyType.multipart:
            for var par in buf.multipart where par.enabled {
                par.name = try res(par.name)
                par.value = try res(par.value)
                par.path = try res(par.path)
                par.contentType = try res(par.contentType)
                out.multipart.append(par)
            }
        case BodyType.binary:
            out.binaryPath = try res(buf.binaryPath)
        case BodyType.none:
            break
        default:
            out.raw = try res(buf.raw)
        }
        return out
    }
}

nonisolated extension Project {
    /// Konfigurace nadřazených složek requestu `rel` (od kořene); chybějící `_folder.yaml` = prázdná.
    func folderChain(_ rel: String) throws -> [PrepareFolder] {
        var out: [PrepareFolder] = []
        var dir = (rel as NSString).deletingLastPathComponent
        while !dir.isEmpty && dir != "/" {
            do {
                out.append(PrepareFolder(rel: dir, config: try loadFolderConfig(dir)))
            } catch let elem as CoreError where elem.code == .notFound {
                out.append(PrepareFolder(rel: dir, config: FolderConfig()))
            }
            dir = (dir as NSString).deletingLastPathComponent
        }
        return out.reversed()
    }
}
