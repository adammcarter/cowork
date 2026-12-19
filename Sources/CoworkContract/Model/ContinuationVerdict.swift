/// What a dispatch established about the conversation it attempted to continue.
///
/// Three values and no fourth. `unwitnessed` is what a caller branches on when
/// the comparison itself failed — a different handle came back, or none did —
/// and the forfeited spelling is what a caller branches on when the comparison
/// held and was not cowork's to believe. Using the forfeited word for a failed
/// comparison would tell a caller the wrong thing about why.
public enum ContinuationVerdict: String, Sendable, Equatable {
  case continued
  case unwitnessed
  case forfeited = "unwitnessed_after_acknowledged_backend_change"
}
