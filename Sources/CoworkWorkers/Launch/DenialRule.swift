/// Cowork's own standing line, in front of every worker's prose.
///
/// A worker that is refused a permission and quietly finds another way round it
/// is worse than one that stops: the caller gets work nobody sanctioned and no
/// word that anything was refused. So cowork says this itself, on every
/// dispatch, ahead of whatever the caller had to say — the caller can add to it
/// and cannot displace it. It names tell_parent only to a worker that was
/// handed it; any other worker is told to say so in its final answer.
public enum DenialRule {
  /// The rule as a worker without cowork's worker server hears it.
  public static let text =
    "If a permission or approval is denied, report it in your final answer and stop; "
      + "never work around it."

  /// The rule as a worker handed the built-in worker server hears it.
  public static let talkBackText =
    "If a permission or approval is denied, report it with tell_parent and stop; "
      + "never work around it."

  /// The rule, then the caller's words after one blank line. Absent or empty
  /// prose leaves the rule standing on its own rather than trailing whitespace.
  /// A worker is not handed cowork's server unless the launcher says it was.
  public static func ahead(of prose: String?, talksBack: Bool = false) -> String {
    let rule = talksBack ? talkBackText : text
    guard let prose, !prose.isEmpty else { return rule }
    return rule + "\n\n" + prose
  }
}
