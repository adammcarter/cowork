import Foundation

/// An opaque identifier cowork minted. Callers never supply one and can infer
/// nothing from it (ADR 016 clause 3).
public struct DispatchID: Sendable, Hashable {
    public let value: String

    init() {
        value = "d_" + UUID().uuidString
    }

    /// Rebuilding an identifier that was already minted and written down — a
    /// store reading its own records back. Not a way to invent one.
    init(value: String) {
        self.value = value
    }
}
