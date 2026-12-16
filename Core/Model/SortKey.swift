import Foundation

/// Klíč jednorázového seřazení obsahu složky.
nonisolated enum SortKey: Sendable {
    case name
    case method

    private static let methods = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]

    /// Stabilní pořadí: podle metody (neznámé na konec) a v rámci ní podle názvu.
    func sorted(_ nodes: [TreeNode]) -> [TreeNode] {
        func rank(_ node: TreeNode) -> Int {
            guard self == .method else { return 0 }
            return Self.methods.firstIndex(of: node.method.uppercased()) ?? Self.methods.count
        }
        return nodes.sorted { lhs, rhs in
            let (ra, rb) = (rank(lhs), rank(rhs))
            if ra != rb { return ra < rb }
            if self == .method && lhs.method != rhs.method { return lhs.method < rhs.method }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }
}
