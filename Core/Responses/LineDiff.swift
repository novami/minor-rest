import Foundation

/// Řádkový diff (Myers) a text uložené verze pro porovnání.
nonisolated enum LineDiff {
    enum Kind: Sendable { case same, added, removed }

    struct Line: Sendable, Equatable {
        var kind: Kind
        var text: String
    }

    /// Víc rozdílných řádků se nehledá (čas a paměť rostou s druhou mocninou), střed se ukáže jako celý nahrazený.
    static let maxEdits = 1000

    static func diff(_ arg: [String], _ buf: [String]) -> [Line] {
        let shorter = min(arg.count, buf.count)
        var head = 0
        while head < shorter, arg[head] == buf[head] { head += 1 }
        var tail = 0
        while tail < shorter - head, arg[arg.count - 1 - tail] == buf[buf.count - 1 - tail] { tail += 1 }
        let old = Array(arg[head..<arg.count - tail])
        let new = Array(buf[head..<buf.count - tail])
        let middle =
            myers(old, new)
            ?? old.map { Line(kind: .removed, text: $0) } + new.map { Line(kind: .added, text: $0) }
        return arg.prefix(head).map { Line(kind: .same, text: $0) } + middle
            + arg.suffix(tail).map { Line(kind: .same, text: $0) }
    }

    /// Nejkratší diff; nil = víc než `maxEdits` změn.
    private static func myers(_ arg: [String], _ buf: [String]) -> [Line]? {
        let num = arg.count
        let map = buf.count
        guard num + map > 0 else { return [] }
        let limit = min(num + map, maxEdits)
        let mid = limit + 1
        var val = [Int](repeating: 0, count: 2 * mid + 1)
        /// Krok `dat` používá jen diagonály −dat−1…dat+1, víc se neukládá.
        var trace: [[Int]] = []
        for dat in 0...limit {
            trace.append(Array(val[(mid - dat - 1)...(mid + dat + 1)]))
            for key in stride(from: -dat, through: dat, by: 2) {
                var x =
                    (key == -dat || (key != dat && val[mid + key - 1] < val[mid + key + 1]))
                    ? val[mid + key + 1] : val[mid + key - 1] + 1
                var y = x - key
                while x < num, y < map, arg[x] == buf[y] {
                    x += 1
                    y += 1
                }
                val[mid + key] = x
                if x >= num, y >= map { return backtrack(trace, arg, buf) }
            }
        }
        return nil
    }

    /// Řádky diffu zpětným průchodem uložených kroků.
    private static func backtrack(_ trace: [[Int]], _ arg: [String], _ buf: [String]) -> [Line] {
        var out: [Line] = []
        var x = arg.count
        var y = buf.count
        for dat in stride(from: trace.count - 1, through: 0, by: -1) {
            let val = trace[dat]
            let mid = dat + 1
            let key = x - y
            let prev = (key == -dat || (key != dat && val[mid + key - 1] < val[mid + key + 1])) ? key + 1 : key - 1
            let px = val[mid + prev]
            let py = px - prev
            while x > px, y > py {
                x -= 1
                y -= 1
                out.append(Line(kind: .same, text: arg[x]))
            }
            if dat > 0 {
                if x == px {
                    y -= 1
                    out.append(Line(kind: .added, text: buf[y]))
                } else {
                    x -= 1
                    out.append(Line(kind: .removed, text: arg[x]))
                }
            }
        }
        return out.reversed()
    }

    /// Diff jako text s prefixy `+ ` / `- ` / dva mezery; beze změn delší než 2·`context` řádků se sbalí (`@@ …`).
    static func render(_ lines: [Line], context: Int = 3) -> String {
        var keep = [Bool](repeating: false, count: lines.count)
        for (i, lst) in lines.enumerated() where lst.kind != .same {
            for j in Swift.max(0, i - context)...Swift.min(lines.count - 1, i + context) { keep[j] = true }
        }
        var out: [String] = []
        var skipped = 0
        for (i, lst) in lines.enumerated() {
            if !keep[i] {
                skipped += 1
                continue
            }
            if skipped > 0 {
                out.append("@@ \(skipped) @@")
                skipped = 0
            }
            out.append((lst.kind == .added ? "+ " : lst.kind == .removed ? "- " : "  ") + lst.text)
        }
        if skipped > 0 { out.append("@@ \(skipped) @@") }
        return out.joined(separator: "\n")
    }

    /// Text verze: stavový řádek, hlavičky, prázdný řádek, tělo v jeho kódování (binární = zástupný text).
    static func text(_ elem: SavedResponse, body: Data) -> [String] {
        let charset = elem.response.charset
        var lst = ["\(elem.response.status) \(elem.response.statusText)".trimmingCharacters(in: .whitespaces)]
        lst += elem.response.headers.map { "\($0.name): \($0.value)" }
        lst.append("")
        if let str = charset.isEmpty ? String(data: body, encoding: .utf8) : ContentSniff.toUTF8(body, charset) {
            lst += str.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        } else {
            lst.append("<binary \(body.count) B>")
        }
        return lst
    }
}
