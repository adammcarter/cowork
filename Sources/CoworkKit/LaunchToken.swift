import Foundation

/// What ties a spawn to the authorisation that permitted it.
///
/// The guardian is handed one when a launch is authorised and hands it back
/// when it registers the process it spawned. Without it, a guardian left over
/// from an earlier attempt could register itself over a slot it no longer owns,
/// and the registry would hold the identity of one worker while a different one
/// ran unattended.
///
/// Minted by cowork and handed back, never invented from outside — the same
/// rule `DispatchID` and `Epoch` keep, and for the same reason: a value a caller
/// could choose proves nothing about who issued it.
public struct LaunchToken: Equatable, Sendable {
    public let value: String

    /// A fresh token for one authorisation.
    ///
    /// Never derived from the dispatch identifier, which every caller already
    /// knows. A token anybody could compute would identify the dispatch and not
    /// the attempt, and the stale guardian this exists to refuse would pass.
    init() {
        value = "l_" + UUID().uuidString
    }

    /// Rebuilding a token that was already minted and handed out.
    init(value: String) {
        self.value = value
    }
}
