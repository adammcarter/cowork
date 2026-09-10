/// Cowork's own standing line, in front of every worker's prose.
///
/// A worker that is refused a permission and quietly finds another way round it
/// is worse than one that stops: the caller gets work nobody sanctioned and no
/// word that anything was refused. So cowork says this itself, on every
/// dispatch, ahead of whatever the caller had to say — the caller can add to it
/// and cannot displace it.
public enum DenialRule {
  public static let text =
    "If a permission or approval is denied, report it with tell_parent and stop; "
      + "never work around it."

  /// The rule, then the caller's words after one blank line. Absent or empty
  /// prose leaves the rule standing on its own rather than trailing whitespace.
  public static func ahead(of prose: String?) -> String {
    guard let prose, !prose.isEmpty else { return text }
    return text + "\n\n" + prose
  }
}
