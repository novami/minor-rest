import Foundation
import MinorUpdater

/// Lokalizovaný text chyby jádra: `errors.<kód>` + detail v závorce; neznámá chyba = její popis.
@MainActor
func errorText(_ error: Error) -> String {
    guard let elem = error as? CoreError else { return String(describing: error) }
    let key = "errors.\(elem.code.rawValue)"
    let message = t(key)
    if message == key { return elem.description }
    return elem.detail.isEmpty ? message : "\(message) (\(detailText(elem.detail)))"
}

/// Lokalizovaný text chybového kódu (např. `TreeNode.error`).
@MainActor
func errorText(code: String) -> String {
    let message = t("errors.\(code)")
    return message == "errors.\(code)" ? code : message
}

/// Chyba pro chybový panel: lokalizovaná zpráva a technický detail zvlášť.
struct ErrorParts: Equatable {
    var message: String
    var detail: String

    @MainActor init(_ error: Error) {
        guard let elem = error as? CoreError else {
            (message, detail) = (String(describing: error), "")
            return
        }
        let key = "errors.\(elem.code.rawValue)"
        let map = t(key)
        (message, detail) = (map == key ? elem.code.rawValue : map, detailText(elem.detail))
    }
}

/// Technický detail chyby v jazyce aplikace. Jádro píše detaily anglicky, texty jsou v lokalizaci pod
/// `detail.<anglický text>`, kde hodnoty nahrazuje `{0}`, `{1}`. Neznámý detail zůstane, jak je.
@MainActor
func detailText(_ detail: String) -> String {
    let position = /line (\d+), column (\d+): (.*?), "(.*)"/.dotMatchesNewlines()
    if let match = detail.wholeMatch(of: position) {
        let message = String(match.3)
        return t("detail.position", [
            "line": String(match.1), "column": String(match.2), "message": phrase(message) ?? message,
            "text": String(match.4),
        ])
    }
    if let text = phrase(detail) { return text }
    // Před dvojtečkou bývá řádek, klíč nebo soubor, u „already exists“ je za ní cesta.
    for colon in detail.ranges(of: ": ") {
        let head = String(detail[..<colon.lowerBound])
        let tail = String(detail[colon.upperBound...])
        let (before, after) = (phrase(head), phrase(tail))
        if before != nil || after != nil { return "\(before ?? head): \(after ?? tail)" }
    }
    return detail
}

/// Přeložená věta bez pozice, nil pro neznámou.
@MainActor
private func phrase(_ text: String) -> String? {
    var values: [String: String] = [:]
    let value = /'.'|'[^']*'|"[^"]*"|\w+\(\)|0x[0-9A-F]{2}|\d+/.dotMatchesNewlines()
    let template = text.replacing(value) { match in
        let name = String(values.count)
        values[name] = String(match.output)
        return "{\(name)}"
    }
    let key = "detail.\(template)"
    return t(key) == key ? nil : t(key, values)
}

/// Důvod neúspěšné aktualizace v jazyce aplikace. `MinorUpdater` ho předává jako anglický text.
@MainActor
func updateErrorText(_ reason: String) -> String {
    func value(_ error: UpdateError, _ placeholder: String) -> String? {
        let parts = error.localizedDescription.components(separatedBy: placeholder)
        guard parts.count == 2, reason.hasPrefix(parts[0]), reason.hasSuffix(parts[1]) else { return nil }
        return String(reason.dropFirst(parts[0].count).dropLast(parts[1].count))
    }
    if reason == "Updates are disabled for unsigned builds" { return t("updates.devBuild") }
    if let status = value(.http(0), "0") { return t("updates.error.server", ["status": status]) }
    if let message = value(.adminFailed("?"), "?") { return t("updates.error.admin", ["reason": message]) }
    if let path = value(.quarantineNotRemoved("?"), "?") { return t("updates.error.quarantine", ["path": path]) }
    if value(.signatureInvalid(0), "0") != nil || reason.hasPrefix("Refusing to download the update from ") {
        return t("updates.error.unverified")
    }
    if value(.assetMissing("?"), "?") != nil || value(.invalidRepository("?"), "?") != nil {
        return t("updates.error.release")
    }
    let known: [(UpdateError, String)] = [
        (.digestMismatch, "updates.error.unverified"), (.digestMissing, "updates.error.unverified"),
        (.archiveInvalid, "updates.error.unverified"), (.bundleMismatch, "updates.error.unverified"),
        (.notNewer, "updates.error.release"), (.notWritable, "updates.error.notWritable"),
        (.adminCancelled, "updates.error.noPassword"), (.translocated, "updates.translocated"),
    ]
    return known.first { $0.0.localizedDescription == reason }.map { t($0.1) } ?? reason
}
