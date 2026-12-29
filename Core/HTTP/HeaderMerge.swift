import Foundation

/// Hlavičky jedné úrovně (stejné pořadí úrovní jako proměnné).
nonisolated struct HeaderLevel: Sendable {
    var source: VarSource
    var ref = ""
    var rows: [KeyValue]
}

/// Platná hlavička a úroveň, ze které pochází.
nonisolated struct MergedHeader: Hashable, Sendable {
    var row: KeyValue
    var source: VarSource
    var ref: String
    /// Pořadí úrovně, vyšší = blíž requestu.
    var rank: Int
}

/// Skládání hlaviček: globální → projekt → prostředí → složky → request, bližší úroveň přepíše stejný název.
nonisolated enum HeaderMerge {
    private static let projectRank = 1, firstFolderRank = 3

    static func levels(_ input: PrepareInput) -> [HeaderLevel] {
        [
            HeaderLevel(source: .global, rows: input.globalHeaders),
            HeaderLevel(source: .project, rows: input.project.headers),
            HeaderLevel(source: .environment, rows: input.environmentHeaders)
        ] + input.folders.map { HeaderLevel(source: .folder, ref: $0.rel, rows: $0.config.headers) }
            + [HeaderLevel(source: .request, rows: input.request.headers)]
    }

    /// Názvy zmíněné na bližší úrovni (zapnuté i vypnuté) odstraní zděděné, zapnuté řádky úrovně
    /// se připojí. Vypnutý řádek automatické hlavičky bez zapnutého protějšku ji vypne (`noAuto`).
    static func merge(_ levels: [HeaderLevel], resolve: (String) throws -> String) rethrows
        -> (rows: [MergedHeader], noAuto: [String]) {
        var out: [MergedHeader] = []
        var disabled: Set<String> = []
        for (rank, level) in levels.enumerated() {
            var rows: [MergedHeader] = []
            var names: Set<String> = []
            for var hdr in level.rows {
                hdr.name = try resolve(hdr.name.trimmingCharacters(in: .whitespaces))
                if hdr.name.isEmpty { continue }
                let key = hdr.lowerName
                names.insert(key)
                guard hdr.enabled else {
                    disabled.insert(key)
                    continue
                }
                disabled.remove(key)
                hdr.value = try resolve(hdr.value)
                rows.append(MergedHeader(row: hdr, source: level.source, ref: level.ref, rank: rank))
            }
            out = out.filter { !names.contains($0.row.lowerName) } + rows
        }
        return (out, Prepare.autoHeaders.filter { disabled.contains($0.lowercased()) })
    }

    /// Auth nastavená blíž než zděděná hlavička ji nahradí: Basic a OAuth2 jen `Authorization`, „Bez autorizace“
    /// na složce nebo requestu všechny zamčené. `none` projektu je jen výchozí stav a nic neruší.
    static func dropOverridden(
        _ rows: [MergedHeader], by auth: (auth: Auth, source: String), folders: [PrepareFolder]
    ) -> [MergedHeader] {
        let rank: Int
        switch auth.source {
        case AuthApply.sourceProject: rank = projectRank
        case AuthApply.sourceRequest: rank = firstFolderRank + folders.count
        default:
            rank = firstFolderRank + (folders.firstIndex { AuthApply.folderPrefix + $0.rel == auth.source } ?? 0)
        }
        switch auth.auth.type {
        case AuthType.basic, AuthType.oauth2:
            return rows.filter { $0.rank >= rank || $0.row.lowerName != "authorization" }
        case AuthType.none where rank >= firstFolderRank:
            return rows.filter { $0.rank >= rank || !$0.row.isSecret }
        default:
            return rows
        }
    }

    /// Co request zdědí (nevyhodnocené hodnoty) – pro přehled pod hlavičkami requestu.
    static func inherited(_ input: PrepareInput) -> [MergedHeader] {
        let rows = merge(levels(input).dropLast()) { $0 }.rows
        let auth = AuthApply.effective(input.request.auth, folders: input.folders, project: input.project.auth)
        return dropOverridden(rows, by: auth, folders: input.folders)
    }
}
