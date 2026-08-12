import Foundation

/// The cooperative attribution cowork records for one dispatch (ADR 015).
///
/// Each accepting server derives this once under ADR 015. A root which is not
/// present in the host is freshly minted; absence never becomes a shared unknown
/// attribution bucket.
public struct Lineage: Equatable, Sendable {
    public let parent: String
    public let root: String

    /// Mint `s_` plus a fresh UUID, with `parent == root`.
    public static func minted() -> Lineage {
        let root = "s_" + UUID().uuidString
        return Lineage(parent: root, root: root)
    }

    /// Derive only from non-empty `COWORK_DISPATCH_ID` and
    /// `COWORK_ROOT_ID`, falling back to one freshly minted root.
    public static func derived(from host: [String: String]) -> Lineage {
        let minted = minted()
        let root = host["COWORK_ROOT_ID"].flatMap { $0.isEmpty ? nil : $0 } ?? minted.root
        let parent = host["COWORK_DISPATCH_ID"].flatMap { $0.isEmpty ? nil : $0 } ?? root
        return Lineage(parent: parent, root: root)
    }
}
