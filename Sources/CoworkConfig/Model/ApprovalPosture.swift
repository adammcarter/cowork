/// The posture a `[cli.<row>]`'s own `args` implement, declared rather than
/// inferred.
///
/// Cowork cannot read a program's flags and tell whether the worker will be
/// asked before it acts, so the row's author says which of these its arguments
/// buy. Nothing is defaulted from a flag's spelling, and nothing bypasses
/// approval because a row was picked by name: a `bypass` row is refused unless
/// the dispatch itself asked for it.
public enum ApprovalPosture: String, Codable, Equatable, Sendable, CaseIterable {
  /// The program decides for itself within its own safe defaults.
  case auto
  /// The program acts only within a declared allow list, and asks otherwise.
  case allowList = "allow_list"
  /// The program acts without asking. Never reached by accident.
  case bypass
}
