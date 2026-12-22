import Foundation
import Synchronization

/// Kam smí redirect nést citlivé hlavičky a tělo.
nonisolated enum RedirectPolicy {
    private static let known = [
        "authorization", "proxy-authorization", "cookie", "x-api-key", "api-key", "apikey", "x-auth-token"
    ]

    static func sensitiveNames(_ extra: [String]) -> Set<String> {
        Set(known).union(extra.map { $0.lowercased() })
    }

    /// Stejné schéma, host i port; navíc povýšení `http` → `https` na výchozích portech.
    static func isTrusted(from: URL?, to: URL?) -> Bool {
        guard let from, let to, let fromHost = from.host()?.lowercased(), fromHost == to.host()?.lowercased()
        else { return false }
        func scheme(_ url: URL) -> String { url.scheme?.lowercased() ?? "" }
        func port(_ url: URL) -> Int { url.port ?? (scheme(url) == "https" ? 443 : 80) }
        if scheme(from) == scheme(to) { return port(from) == port(to) }
        return scheme(from) == "http" && scheme(to) == "https" && port(from) == 80 && port(to) == 443
    }
}

// MARK: - Delegát jednoho odeslání

/// Výsledek z delegáta (jen Sendable hodnoty).
nonisolated struct RunOutcome: Sendable {
    var error: CoreError?
    var status = 0
    var proto = ""
    var headers: [KeyValue] = []
    /// Přijaté cookies celého běhu (i ze skoků redirectu).
    var cookies: [Cookie] = []
    var body = ResponseBody.data(Data())
    var truncated = false
    var redirects: [Redirect] = []
    var sentMethod = ""
    var sentURL = ""
    var sentHeaders: [KeyValue] = []
    var timing = Timing()
    var sizes = Sizes()
    var remoteAddr = ""
    var localAddr = ""
    var tls: TLSInfo?
}

nonisolated final class RunDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private struct State {
        var continuation: CheckedContinuation<RunOutcome, Never>?
        var task: URLSessionTask?
        var cause: CoreError?
        var sink: BodySink
        var redirects: [Redirect] = []
        var cookies: [Cookie] = []
        /// Původní adresa a citlivé hlavičky requestu (při redirectu jinam se neposílají).
        var origin: URL?
        var sensitive: [String: String] = [:]
        var proto = ""
        var metrics = RunOutcome()
        /// Leaf certifikát podle hostu (subjekt, vydavatel, expirace).
        var certs: [String: TLSInfo] = [:]
        /// Čekání na potvrzení redirectu (nepočítá se do časového limitu).
        var waited = Duration.zero
        var waitingSince: ContinuousClock.Instant?
    }

    private let state: Mutex<State>
    private let options: HTTPEngine.Options
    private let payload: Payload
    private let jar: CookieJar?
    private let userCookie: String?

    private let sensitiveNames: Set<String>
    private let protocolClasses: [AnyClass]
    private let confirmBodyRedirect: HTTPEngine.RedirectConfirm?

    init(
        options: HTTPEngine.Options, payload: Payload, jar: CookieJar? = nil, userCookie: String? = nil,
        sensitiveNames: [String] = [], protocolClasses: [AnyClass] = [],
        confirmBodyRedirect: HTTPEngine.RedirectConfirm? = nil
    ) {
        self.confirmBodyRedirect = confirmBodyRedirect
        self.protocolClasses = protocolClasses
        self.sensitiveNames = RedirectPolicy.sensitiveNames(sensitiveNames)
        self.options = options
        self.payload = payload
        self.jar = jar
        self.userCookie = userCookie
        state = Mutex(State(sink: BodySink(max: options.maxBodyBytes)))
    }

    func run(_ req: URLRequest) async -> RunOutcome {
        await withCheckedContinuation { (cur: CheckedContinuation<RunOutcome, Never>) in
            let cfg = URLSessionConfiguration.ephemeral
            cfg.urlCache = nil
            if !protocolClasses.isEmpty { cfg.protocolClasses = protocolClasses }
            cfg.httpCookieStorage = nil
            cfg.httpShouldSetCookies = false
            cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            // Celkový limit hlídá engine; tohle je jen limit nečinnosti.
            // S dialogem redirectu by limit nečinnosti vypršel během čekání na uživatele.
            cfg.timeoutIntervalForRequest =
                options.timeoutMs > 0 && confirmBodyRedirect == nil
                ? Double(options.timeoutMs) / 1000 + 5 : 7 * 86400
            cfg.timeoutIntervalForResource = 7 * 86400
            if let par = options.proxy.dictionary { cfg.connectionProxyDictionary = par }
            let session = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
            let task = session.dataTask(with: req)
            let canceled = state.withLock { str in
                str.origin = req.url
                str.sensitive = (req.allHTTPHeaderFields ?? [:]).filter { sensitiveNames.contains($0.key.lowercased()) }
                str.continuation = cur
                str.task = task
                return str.cause != nil
            }
            task.resume()
            if canceled { task.cancel() }
        }
    }

    /// Zruší task s příčinou (první příčina vyhrává).
    func cancel(_ cause: CoreError) {
        let task = state.withLock { str -> URLSessionTask? in
            if str.cause == nil { str.cause = cause }
            return str.task
        }
        task?.cancel()
    }

    /// Celkový čas strávený čekáním na uživatele, včetně právě probíhajícího.
    var waited: Duration {
        state.withLock { str in str.waited + (str.waitingSince.map { $0.duration(to: .now) } ?? .zero) }
    }

    func urlSession(
        _ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let space = challenge.protectionSpace
        if space.authenticationMethod == NSURLAuthenticationMethodServerTrust, let trust = space.serverTrust,
            let cur = TLSNames.certificate(trust) {
            var info = TLSInfo()
            (info.subject, info.issuer, info.notAfter) = (cur.subject, cur.issuer, cur.notAfter)
            state.withLock { $0.certs[space.host.lowercased()] = info }
        }
        if space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
            !options.verifyTLS, options.insecureHosts?.contains(space.host.lowercased()) ?? true,
            let trust = space.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    /// Cookies z odpovědi: do výsledku běhu a do jaru.
    private func receiveCookies(_ resVal: HTTPURLResponse) {
        guard let val = resVal.value(forHTTPHeaderField: "Set-Cookie"), let urlVal = resVal.url else { return }
        let got = SetCookie.parse(SetCookie.split(val), for: urlVal)
        guard !got.isEmpty else { return }
        jar?.store(got)
        state.withLock { str in
            for cur in got {
                str.cookies.removeAll { $0.name == cur.name && $0.domain == cur.domain && $0.path == cur.path }
                str.cookies.append(cur)
            }
        }
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        receiveCookies(response)
        let (origin, sensitive) = state.withLock { ($0.origin, $0.sensitive) }
        let trusted = RedirectPolicy.isTrusted(from: origin, to: request.url)
        guard options.followRedirects, trusted || !options.sameOriginRedirectsOnly else {
            return completionHandler(nil)
        }
        let prev = task.currentRequest
        let hop = Redirect(
            status: response.statusCode, method: prev?.httpMethod ?? "",
            url: prev?.url?.absoluteString ?? "",
            location: response.value(forHTTPHeaderField: "Location") ?? request.url?.absoluteString ?? "")
        if state.withLock({ $0.redirects.count }) >= options.maxRedirects {
            state.withLock { $0.redirects.append(hop) }
            cancel(CoreError(.redirectLimit, String(options.maxRedirects)))
            return completionHandler(nil)
        }
        var next = request
        for (name, value) in sensitive { next.setValue(trusted ? value : nil, forHTTPHeaderField: name) }
        if let jar, let urlVal = request.url {
            next.setValue(
                HTTPEngine.cookieHeader(trusted ? userCookie : nil, jar.header(for: urlVal)),
                forHTTPHeaderField: "Cookie")
        }
        // 307/308 (a zachovaná metoda) pošlou tělo znovu: na jinou adresu jen se souhlasem.
        let method = next.httpMethod ?? ""
        let resends = [307, 308].contains(response.statusCode) || ![HTTPMethod.get, HTTPMethod.head].contains(method)
        guard !trusted, resends, !payload.isEmpty, let target = next.url else {
            state.withLock { $0.redirects.append(hop) }
            return completionHandler(next)
        }
        // Bez potvrzení se vrátí samotná odpověď 3xx.
        guard let confirm = confirmBodyRedirect else { return completionHandler(nil) }
        state.withLock { $0.waitingSince = .now }
        Task { [next] in
            let allowed = await confirm(target)
            state.withLock { str in
                str.waited += str.waitingSince.map { $0.duration(to: .now) } ?? .zero
                str.waitingSince = nil
                if allowed { str.redirects.append(hop) }
            }
            completionHandler(allowed ? next : nil)
        }
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        needNewBodyStream completionHandler: @escaping @Sendable (InputStream?) -> Void
    ) {
        completionHandler(payload.stream())
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let resVal = state.withLock { str -> Result<Bool, CoreError> in
            do throws(CoreError) { return .success(try str.sink.append(data)) } catch { return .failure(error) }
        }
        switch resVal {
        case .success(true): break
        case .success(false): dataTask.cancel()  // limit maxBodyBytes → truncated, odpověď platí
        case .failure(let elem): cancel(elem)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        guard let txt = metrics.transactionMetrics.last else { return }
        var map = RunOutcome()
        func ms(_ arg: Date?, _ buf: Date?) -> Double {
            guard let arg, let buf else { return 0 }
            return max(0, buf.timeIntervalSince(arg) * 1000)
        }
        map.timing.dnsMs = ms(txt.domainLookupStartDate, txt.domainLookupEndDate)
        map.timing.connectMs = ms(txt.connectStartDate, txt.secureConnectionStartDate ?? txt.connectEndDate)
        map.timing.tlsMs = ms(txt.secureConnectionStartDate, txt.secureConnectionEndDate)
        map.timing.ttfbMs = ms(txt.requestEndDate, txt.responseStartDate)
        map.timing.downloadMs = ms(txt.responseStartDate, txt.responseEndDate)
        map.timing.totalMs = metrics.taskInterval.duration * 1000
        map.timing.reused = txt.isReusedConnection
        map.remoteAddr = Self.address(txt.remoteAddress, txt.remotePort)
        map.localAddr = Self.address(txt.localAddress, txt.localPort)
        map.sizes.reqHeaders = txt.countOfRequestHeaderBytesSent
        map.sizes.reqBody = txt.countOfRequestBodyBytesSent
        map.sizes.headers = txt.countOfResponseHeaderBytesReceived
        map.sizes.bodyWire = txt.countOfResponseBodyBytesReceived
        map.sizes.bodyDecoded = txt.countOfResponseBodyBytesAfterDecoding
        if let val = txt.negotiatedTLSProtocolVersion {
            var info = TLSInfo()
            info.version = TLSNames.version(val.rawValue)
            info.cipher = txt.negotiatedTLSCipherSuite.map { TLSNames.cipher($0.rawValue) } ?? ""
            info.serverName = txt.request.url?.host() ?? ""
            map.tls = info
        }
        let proto = txt.networkProtocolName ?? ""
        state.withLock { str in
            str.metrics = map
            str.proto = proto
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        session.finishTasksAndInvalidate()
        if let resVal = task.response as? HTTPURLResponse { receiveCookies(resVal) }
        let sent = task.currentRequest
        let cur = state.withLock { str -> (CheckedContinuation<RunOutcome, Never>?, RunOutcome) in
            var out = str.metrics
            out.redirects = str.redirects
            out.cookies = str.cookies
            out.proto = HTTPStatus.proto(str.proto)
            if let cause = str.cause {
                out.error = cause
            } else if let error, !str.sink.truncated {
                out.error = Self.classify(error)
            }
            if var tls = out.tls, let cert = str.certs[tls.serverName.lowercased()] {
                (tls.subject, tls.issuer, tls.notAfter) = (cert.subject, cert.issuer, cert.notAfter)
                out.tls = tls
            }
            if out.error == nil {
                out.truncated = str.sink.truncated
                out.body = str.sink.finish()
            } else {
                str.sink.discard()
            }
            defer {
                str.continuation = nil
                str.task = nil
            }
            return (str.continuation, out)
        }
        var out = cur.1
        out.sentMethod = sent?.httpMethod ?? ""
        out.sentURL = sent?.url?.absoluteString ?? ""
        out.sentHeaders = Self.sentHeaders(sent, proto: out.proto)
        if out.error == nil, let resVal = task.response as? HTTPURLResponse {
            out.status = resVal.statusCode
            out.headers = Self.rows(
                resVal.allHeaderFields.reduce(into: [String: String]()) { $0["\($1.key)"] = "\($1.value)" })
        } else if out.error == nil {
            out.body.remove()
            out.body = .data(Data())
            out.error = CoreError(.netError, "no response")
        }
        cur.0?.resume(returning: out)
    }

    /// Řádky seřazené podle názvu; sloučené `Set-Cookie` rozdělí na samostatné řádky.
    static func rows(_ hdr: [String: String]) -> [KeyValue] {
        hdr.sorted { $0.key.lowercased() < $1.key.lowercased() }.flatMap { keyVal, val in
            keyVal.lowercased() == "set-cookie"
                ? SetCookie.split(val).map { KeyValue(name: keyVal, value: $0) } : [KeyValue(name: keyVal, value: val)]
        }
    }

    /// Hlavičky z `currentRequest` (bez prázdných – ty se neodešlou) + odvozené `Host`, `Connection`, `Cache-Control`.
    static func sentHeaders(_ resVal: URLRequest?, proto: String) -> [KeyValue] {
        var hdr = (resVal?.allHTTPHeaderFields ?? [:]).filter { !$0.value.isEmpty }
        let has = Set(hdr.keys.map { $0.lowercased() })
        if !has.contains("host"), let urlVal = resVal?.url, let host = urlVal.host(percentEncoded: false) {
            let name = host.contains(":") ? "[\(host)]" : host
            hdr["Host"] = urlVal.port.map { "\(name):\($0)" } ?? name
        }
        if proto == "HTTP/1.1", !has.contains("connection") { hdr["Connection"] = "keep-alive" }
        // Doplní URLSession kvůli `reloadIgnoringLocalAndRemoteCacheData`.
        if !has.contains("cache-control") { hdr["Cache-Control"] = "no-cache" }
        return rows(hdr)
    }

    static func address(_ ip: String?, _ port: Int?) -> String {
        guard let ip, !ip.isEmpty else { return "" }
        let host = ip.contains(":") ? "[\(ip)]" : ip
        return port.map { "\(host):\($0)" } ?? host
    }

    /// Převod chyby URLSession na kód (kap. 4).
    static func classify(_ error: any Error) -> CoreError {
        let ns = error as NSError
        let detail = ns.localizedDescription
        guard ns.domain == NSURLErrorDomain else { return CoreError(.netError, detail) }
        switch URLError.Code(rawValue: ns.code) {
        case .cannotFindHost, .dnsLookupFailed: return CoreError(.netDNS, detail)
        case .cannotConnectToHost: return CoreError(.netRefused, detail)
        case .timedOut: return CoreError(.netTimeout, detail)
        case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot,
            .serverCertificateNotYetValid, .clientCertificateRejected, .clientCertificateRequired:
            return CoreError(.tlsVerify, detail)
        case .secureConnectionFailed: return CoreError(.tlsError, detail)
        case .cancelled: return CoreError(.canceled)
        case .httpTooManyRedirects: return CoreError(.redirectLimit, detail)
        case .badURL, .unsupportedURL: return CoreError(.urlInvalid, detail)
        default: return CoreError(.netError, detail)
        }
    }
}
