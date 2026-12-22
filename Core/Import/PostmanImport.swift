import Foundation

/// Kolekce Postman v2.x (JSON) → `APISpec`. Složky se zploští do názvu skupiny (`A - B`),
/// skripty a testy se přeskočí s varováním.
nonisolated struct PostmanParser {
    let root: SpecNode
    private var warnings: [String] = []
    private var ops: [APIOperation] = []

    /// Kolekce má `info` se schématem Postman a pole `item`.
    static func matches(_ root: SpecNode) -> Bool {
        let schema = root["info"]["schema"].str?.lowercased() ?? ""
        return root["item"].isSequence && (schema.contains("postman") || root["info"]["_postman_id"].exists)
    }

    init(root: SpecNode) { self.root = root }

    mutating func run() -> APISpec {
        var spec = APISpec()
        spec.postman = true
        spec.title = root["info"]["name"].str ?? ""
        spec.description = Self.text(root["info"]["description"])
        spec.auth = Self.auth(root["auth"])
        spec.varValues = Self.variables(root["variable"])
        walk(root["item"].items, path: [], inherited: spec.auth, base: spec.auth)
        if hasScripts(root) { warn("scripts") }
        spec.operations = ops
        spec.warnings = warnings
        return spec
    }

    private mutating func warn(_ code: String) { if !warnings.contains(code) { warnings.append(code) } }

    private func hasScripts(_ node: SpecNode) -> Bool {
        node["event"].items.contains { !($0["script"]["exec"].items.isEmpty) }
    }

    private mutating func walk(_ items: [SpecNode], path: [String], inherited: Auth?, base: Auth?) {
        for item in items {
            if hasScripts(item) { warn("scripts") }
            if item["request"].exists {
                let auth = ownAuth(item["request"]["auth"]) ?? inherited
                request(item, path: path, auth: auth, base: base)
            } else {
                let name = item["name"].str ?? ""
                walk(
                    item["item"].items, path: name.isEmpty ? path : path + [name],
                    inherited: ownAuth(item["auth"]) ?? inherited, base: base)
            }
        }
    }

    /// Auth uzlu; nepodporovaný typ (OAuth, Digest …) se přeskočí s varováním a platí `none`.
    private mutating func ownAuth(_ node: SpecNode) -> Auth? {
        guard let type = node["type"].str else { return nil }
        if !["bearer", "basic", "apikey", "noauth"].contains(type) { warn("auth: \(type)") }
        return Self.auth(node)
    }

    private mutating func request(_ item: SpecNode, path: [String], auth: Auth?, base: Auth?) {
        let req = item["request"]
        var op = APIOperation()
        op.summary = item["name"].str ?? ""
        op.tag = path.joined(separator: " - ")
        if let short = req.str {  // zkrácený zápis: samotná URL
            op.method = "GET"
            op.url = short
        } else {
            op.method = (req["method"].str ?? "GET").uppercased()
            op.description = Self.text(req["description"])
            let url = Self.url(req["url"])
            op.url = url.base
            op.query = url.query
            op.pathParams = url.pathParams
            op.headers = req["header"].items.compactMap(Self.keyValue)
            op.body = body(req["body"])
            if auth != base { op.auth = auth ?? Auth(type: AuthType.none) }
        }
        ops.append(op)
    }

    // MARK: URL, hlavičky, tělo

    private struct URLParts {
        var base = ""
        var query: [KeyValue] = []
        var pathParams: [PathParam] = []
    }

    private static func url(_ node: SpecNode) -> URLParts {
        var out = URLParts()
        let raw = node.str ?? node["raw"].str ?? ""
        let cut = raw.firstIndex(of: "?")
        out.base = String(cut.map { raw[..<$0] } ?? raw[...])
        if node.isMapping, node["query"].exists {
            out.query = node["query"].items.compactMap(keyValue)
        } else if let cut {
            out.query = raw[raw.index(after: cut)...].split(separator: "&", omittingEmptySubsequences: true).map {
                let pair = $0.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                return KeyValue(name: String(pair[0]), value: pair.count > 1 ? String(pair[1]) : "")
            }
        }
        for par in node["variable"].items {
            guard let name = par["key"].str, !name.isEmpty else { continue }
            out.pathParams.append(
                PathParam(name: name, value: par["value"].str ?? "", description: text(par["description"])))
        }
        return out
    }

    private static func keyValue(_ node: SpecNode) -> KeyValue? {
        guard let name = node["key"].str, !name.isEmpty else { return nil }
        return KeyValue(
            name: name, value: node["value"].str ?? "", enabled: !(node["disabled"].bool ?? false),
            description: text(node["description"]))
    }

    private static func text(_ node: SpecNode) -> String { node.str ?? node["content"].str ?? "" }

    private mutating func body(_ node: SpecNode) -> Body? {
        switch node["mode"].str ?? "" {
        case "raw": return Self.raw(node)
        case "urlencoded":
            return Body(type: BodyType.form, form: node["urlencoded"].items.compactMap(Self.keyValue))
        case "formdata": return Body(type: BodyType.multipart, multipart: Self.multipart(node["formdata"]))
        case "file":
            return Body(type: BodyType.binary, binaryPath: node["file"]["src"].str ?? "")
        case "graphql":
            let query = node["graphql"]["query"].str ?? ""
            let vars = node["graphql"]["variables"].str ?? ""
            var obj: [(String, SpecJSON)] = [("query", .str(query))]
            if !vars.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { obj.append(("variables", .str(vars))) }
            return Body(type: BodyType.json, raw: SpecJSON.obj(obj).compact)
        default:
            return nil
        }
    }

    private static func raw(_ node: SpecNode) -> Body {
        let type =
            switch node["options"]["raw"]["language"].str ?? "text" {
            case "json": BodyType.json
            case "xml": BodyType.xml
            case "html": BodyType.html
            default: BodyType.text
            }
        return Body(type: type, raw: node["raw"].str ?? "")
    }

    private static func multipart(_ node: SpecNode) -> [MultipartPart] {
        node.items.compactMap { part in
            guard let name = part["key"].str, !name.isEmpty else { return nil }
            let file = part["type"].str == "file"
            return MultipartPart(
                name: name, kind: file ? "file" : "text", value: file ? "" : (part["value"].str ?? ""),
                path: file ? (part["src"].str ?? "") : "", contentType: part["contentType"].str ?? "",
                enabled: !(part["disabled"].bool ?? false))
        }
    }

    // MARK: Autentizace a proměnné

    /// `nil` = auth neuvedena, `none` při `noauth`, nepodporované typy dají `none`.
    private static func auth(_ node: SpecNode) -> Auth? {
        guard let type = node["type"].str else { return nil }
        func field(_ key: String) -> String {
            node[type].items.first { $0["key"].str == key }?["value"].str ?? ""
        }
        switch type {
        case "bearer": return Auth(type: AuthType.bearer, bearer: BearerAuth(token: field("token")))
        case "basic":
            let basic = BasicAuth(username: field("username"), password: field("password"))
            return Auth(type: AuthType.basic, basic: basic)
        case "apikey":
            let loc = field("in") == "query" ? "query" : "header"
            let key = APIKeyAuth(key: field("key"), value: field("value"), location: loc)
            return Auth(type: AuthType.apiKey, apiKey: key)
        default: return Auth(type: AuthType.none)
        }
    }

    private static func variables(_ node: SpecNode) -> [Var] {
        node.items.compactMap { item in
            guard let name = item["key"].str ?? item["id"].str, !name.isEmpty else { return nil }
            let secret = item["type"].str == "secret" || OpenAPIImport.secretVars.contains(name)
            return Var(
                name: name, value: item["value"].str ?? "", secret: secret,
                enabled: !(item["disabled"].bool ?? false))
        }
    }
}
