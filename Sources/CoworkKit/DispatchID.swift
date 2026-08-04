import Foundation

/// An opaque identifier cowork minted. Callers never supply one and can infer
/// nothing from it (ADR 016 clause 3).
public struct DispatchID: Sendable, Hashable {
    public let value: String

    init() {
        value = "d_" + UUID().uuidString
    }

    /// Rebuilding an identifier that was already minted and written down — a
    /// store reading its own records back, or the MCP layer taking one a caller
    /// was given and is handing straight back. Not a way to invent one: nothing
    /// here trusts the value, and a string naming no record is refused by
    /// whatever it is asked of (ADR 016 clause 3).
    public init(value: String) {
        self.value = value
    }
}
