import Foundation

/// An opaque identifier cowork minted. Callers never supply one and can infer
/// nothing from it (ADR 016 clause 3).
public struct DispatchID: Sendable, Hashable {
    public let value: String

    init() {
        value = "d_" + UUID().uuidString
    }
}
