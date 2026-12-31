import AppKit
import SwiftUI

/// Co by se zdědilo při `inherit` (platná auth nadřazené úrovně a popis zdroje).
struct InheritedAuth: Equatable {
    var auth: Auth
    var source: String

    /// Platná auth pro úroveň s `inherit` nad `folders` (od kořene) a projektem.
    @MainActor init(folders: [PrepareFolder], project: Auth) {
        let elem = AuthApply.effective(Auth(type: AuthType.inherit), folders: folders, project: project)
        auth = elem.auth
        if elem.source.hasPrefix(AuthApply.folderPrefix) {
            let rel = String(elem.source.dropFirst(AuthApply.folderPrefix.count))
            let name = folders.first { $0.rel == rel }?.config.name ?? ""
            source = t("auth.source.folder", ["name": name.isEmpty ? (rel as NSString).lastPathComponent : name])
        } else {
            source = t("auth.source.project")
        }
    }
}

enum AuthScope { case request, folder, project }

/// Záložka Auth (request, složka, projekt): typ, pole typu (s proměnnými), u `inherit` odkud se dědí,
/// jen Basic a OAuth2. Token nebo API klíč je zamčená hlavička.
struct AuthEditor: View {
    @Environment(\.appFonts) private var fonts
    @Binding var auth: Auth
    let scope: AuthScope
    let projectID: String
    /// `nil` = ještě nenačteno.
    var inherited: InheritedAuth?
    /// Vlastní zapnutá hlavička `Authorization` na téže úrovni (má přednost).
    var manualAuthorization = false
    /// Úroveň, ze které request zdědí zapnutou hlavičku `Authorization`.
    var authorizationSource: String?
    /// Cesta, od které se pro proměnné skládají složky (request: jeho cesta, složka: `<složka>/_`, projekt: nil).
    var oauthRel: String?

    private var types: [String] {
        var all = [AuthType.none, AuthType.basic, AuthType.oauth2]
        if auth.type == AuthType.apiKey { all.append(AuthType.apiKey) }
        if scope != .project { all.insert(AuthType.inherit, at: 0) }
        return all
    }

    private var type: Binding<String> {
        Binding(
            get: {
                AuthApply.isInherit(auth) ? (scope == .project ? AuthType.none : AuthType.inherit) : auth.type
            },
            set: { val in
                // Jeden zápis: druhý by vyšel z hodnoty před prvním a typ by vrátil zpět.
                var changed = auth
                changed.type = val
                if val == AuthType.oauth2 && changed.oauth2 == nil {
                    var opt = OAuth2Auth()
                    (opt.grantType, opt.clientAuth, opt.tokenPlacement, opt.autoRefresh) = (
                        OAuthParams.clientCredentials, "header", "header", true
                    )
                    changed.oauth2 = opt
                }
                auth = changed
            })
    }

    var body: some View {
        Form {
            Section {
                Group {
                    Picker(t("auth.type"), selection: type) {
                        ForEach(types, id: \.self) { Text(Self.typeLabel($0)).tag($0) }
                    }
                    fields
                }
                .listRowInsets(Self.rowInsets)
            } footer: {
                Group {
                    if [AuthType.basic, AuthType.oauth2].contains(auth.type) {
                        if manualAuthorization { Label(t("auth.manualHeader"), systemImage: "info.circle") }
                    } else {
                        Label(headerHint, systemImage: "info.circle")
                    }
                }
                .font(fonts.small).foregroundStyle(.secondary)
            }
            if type.wrappedValue == AuthType.oauth2 {
                Section {
                    OAuthPanel(auth: auth.oauth2 ?? OAuth2Auth(), projectID: projectID, rel: oauthRel)
                        .listRowInsets(Self.rowInsets)
                }
            }
        }
        .settingsForm(fill: scope != .request)
    }

    /// Bez vlastní auth může request přihlašovat hlavička.
    private var headerHint: String {
        if manualAuthorization { return t("auth.ownHeader") }
        if let authorizationSource { return t("auth.inheritedHeader", ["source": authorizationSource]) }
        return t("auth.tokenHint")
    }

    /// Vnitřní odsazení řádků karty (shora, zdola, zleva i zprava).
    private static let rowInsets = EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)

    static func typeLabel(_ type: String) -> String {
        t("auth.type." + (type.isEmpty ? AuthType.inherit : type))
    }

    @ViewBuilder
    private var fields: some View {
        switch type.wrappedValue {
        case AuthType.inherit:
            Text(
                inherited.map { t("auth.inheritFrom", ["type": Self.typeLabel($0.auth.type), "source": $0.source]) }
                    ?? " "
            )
            .foregroundStyle(.secondary)
        case AuthType.none:
            Text(t(scope == .project ? "auth.noneProjectHint" : "auth.noneHint")).foregroundStyle(.secondary)
        case AuthType.basic:
            row("auth.username", field(\.basic, BasicAuth(), \.username))
            row("auth.password", field(\.basic, BasicAuth(), \.password))
        case AuthType.oauth2:
            oauthFields
        case AuthType.apiKey:
            // Jen dříve uložený klíč v query, nový se zadává v parametrech.
            row("auth.key", field(\.apiKey, APIKeyAuth(), \.key, placeholder: "api_key"))
            row("auth.value", field(\.apiKey, APIKeyAuth(), \.value))
        default:
            EmptyView()
        }
    }

    private var oauthGrant: String {
        auth.oauth2.flatMap { $0.grantType.isEmpty ? nil : $0.grantType } ?? OAuthParams.clientCredentials
    }

    @ViewBuilder
    private var oauthFields: some View {
        let opt = auth.oauth2 ?? OAuth2Auth()
        Picker(
            t("auth.oauth.grant"),
            selection: Binding(
                get: { oauthGrant }, set: { val in update(\.oauth2, OAuth2Auth()) { $0.grantType = val } })
        ) {
            ForEach([OAuthParams.clientCredentials, OAuthParams.password], id: \.self) {
                Text(t("auth.oauth.grant." + $0)).tag($0)
            }
        }
        row("auth.oauth.tokenURL", field(\.oauth2, OAuth2Auth(), \.tokenURL, placeholder: "{{baseUrl}}/oauth/token"))
        row("auth.oauth.clientID", field(\.oauth2, OAuth2Auth(), \.clientID))
        row("auth.oauth.clientSecret", field(\.oauth2, OAuth2Auth(), \.clientSecret))
        row("auth.oauth.scope", field(\.oauth2, OAuth2Auth(), \.scope))
        if oauthGrant == OAuthParams.password {
            row("auth.username", field(\.oauth2, OAuth2Auth(), \.username))
            row("auth.password", field(\.oauth2, OAuth2Auth(), \.password))
        }
        Picker(
            t("auth.oauth.clientAuth"),
            selection: Binding(
                get: { opt.clientAuth == "body" ? "body" : "header" },
                set: { val in update(\.oauth2, OAuth2Auth()) { $0.clientAuth = val } })
        ) {
            Text(t("auth.oauth.clientAuth.header")).tag("header")
            Text(t("auth.oauth.clientAuth.body")).tag("body")
        }
        .pickerStyle(.segmented)
        Picker(
            t("auth.oauth.placement"),
            selection: Binding(
                get: { opt.tokenPlacement == "query" ? "query" : "header" },
                set: { val in update(\.oauth2, OAuth2Auth()) { $0.tokenPlacement = val } })
        ) {
            Text(t("auth.location.header")).tag("header")
            Text(t("auth.location.query")).tag("query")
        }
        .pickerStyle(.segmented)
        if opt.tokenPlacement != "query" {
            row("auth.prefix", field(\.oauth2, OAuth2Auth(), \.headerPrefix, placeholder: "Bearer"))
        }
        Toggle(
            t("auth.oauth.autoRefresh"),
            isOn: Binding(
                get: { opt.autoRefresh },
                set: { val in update(\.oauth2, OAuth2Auth()) { $0.autoRefresh = val } }))
    }

    private func row(_ key: String, _ field: some View) -> some View {
        LabeledContent(t(key)) { field.frame(maxWidth: 420) }
    }

    private func field<A: Equatable>(
        _ part: WritableKeyPath<Auth, A?>, _ empty: A, _ key: WritableKeyPath<A, String>,
        placeholder: String = ""
    ) -> some View {
        VarField(
            text: Binding(
                get: { auth[keyPath: part]?[keyPath: key] ?? "" },
                set: { val in update(part, empty) { $0[keyPath: key] = val } }),
            placeholder: placeholder, font: fonts.codeNSFont)
    }

    private func update<A>(_ part: WritableKeyPath<Auth, A?>, _ empty: A, _ change: (inout A) -> Void) {
        var arg = auth
        var value = arg[keyPath: part] ?? empty
        change(&value)
        arg[keyPath: part] = value
        auth = arg
    }
}

/// Stav tokenu OAuth2 a akce Získat / Obnovit / Smazat (PLAN 8.5).
private struct OAuthPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appFonts) private var fonts
    let auth: OAuth2Auth
    let projectID: String
    let rel: String?

    @State private var info: TokenInfo?
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.sm) {
            HStack(spacing: Metrics.md) {
                Text(status).foregroundStyle(.secondary)
                Spacer().frame(width: 8)
                Button(t("auth.oauth.get")) { run { par, opt, cur in _ = try await cur.fetchToken(par, options: opt) } }
                    .disabled(busy)
                Button(t("auth.oauth.refresh")) {
                    run { par, opt, cur in _ = try await cur.refresh(par, options: opt) }
                }
                .disabled(busy || info?.hasRefresh != true)
                Button(t("auth.oauth.clear")) { run { par, _, cur in try await cur.clearToken(par) } }
                    .disabled(busy || info == nil)
                if busy { ProgressView().controlSize(.small) }
            }
            if let error { Text(error).foregroundStyle(.red).font(fonts.small).textSelection(.enabled) }
        }
        .task(id: "\(auth.hashValue)|\(model.vars.revision)") { await reload() }
    }

    private var status: String {
        guard let info else { return t("auth.oauth.state.none") }
        guard let elem = info.expiresAt else { return t("auth.oauth.state.noExpiry") }
        let when = elem.formatted(date: .abbreviated, time: .standard)
        return info.isExpired()
            ? t("auth.oauth.state.expired", ["when": when]) : t("auth.oauth.state.valid", ["when": when])
    }

    private func reload() async {
        guard let (par, _) = try? await model.runs.oauthParams(auth, projectID: projectID, rel: rel) else {
            info = nil
            return
        }
        info = await model.runs.oauth.tokenInfo(par)
    }

    private func run(_ action: @escaping (OAuthParams, HTTPEngine.Options, OAuthClient) async throws -> Void) {
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                let (par, opt) = try await model.runs.oauthParams(auth, projectID: projectID, rel: rel, sending: true)
                try await action(par, opt, model.runs.oauth)
            } catch let error as CoreError where error.code == .canceled {
                // odmítnuto uživatelem
            } catch {
                self.error = errorText(error)
            }
            await reload()
        }
    }
}
