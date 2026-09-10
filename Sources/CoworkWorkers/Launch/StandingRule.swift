import CoworkConfig

/// Which route cowork's denial rule took to this worker.
///
/// A row that can carry standing text gets the rule in its carrier, where it
/// sits in front of the caller's prose. A row that cannot has it prepended to
/// the task instead, because the alternative is a worker that never hears it.
/// The record says which, so a reader never has to guess where the rule went.
public enum StandingRule: String, Sendable {
  case carrier
  case task

  public static func of(_ row: any CLIDescribing) -> StandingRule {
    row.standingFile?.isEmpty == false && row.standingArgs?.isEmpty == false ? .carrier : .task
  }
}
