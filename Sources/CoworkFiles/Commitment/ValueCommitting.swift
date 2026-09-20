//: @use-case:files.commitment.a_commitment_discloses_nothing_about_its_value#code
/// Commits to a value cowork may COMPARE and may not write down.
///
/// A configured secret decides what a process is — one account's key at the
/// first dispatch and another's at the follow-up is a different account under
/// an unchanged name — so equality has to be decidable across processes and
/// hours. Storing the value would make it recoverable from the record; storing
/// only the NAME it was configured under misses the change entirely. A
/// commitment is the third answer: decidable, and not the bytes.
public protocol ValueCommitting: Sendable {
  /// The commitment to one value, bound to the name it was configured under.
  ///
  /// The name is part of the message rather than only the map key, so moving a
  /// value from one entry to another is a change and not a pair of
  /// coincidences that cancel out. `nil` is a value like any other: a name
  /// nothing answers commits to its own absence.
  func commitment(to value: String?, named name: String) -> String
}

//: @use-case:end files.commitment.a_commitment_discloses_nothing_about_its_value#code
