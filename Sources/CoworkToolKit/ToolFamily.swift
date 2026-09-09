/// Which set of tools a name belongs to, and the one picture that set is drawn
/// as.
///
/// One drawing per FAMILY, not per tool: nineteen drawings would be decoration,
/// and what a person scanning a client's list needs is to see which job each
/// entry does. Every tool carries one, because a half-populated list is worse
/// than an empty one — an icon beside some names and not others reads as a
/// distinction cowork never made.
///
/// A family is DECLARED by each schema rather than derived from the name's
/// prefix, so a tool added to the wrong set is a compile error at its own
/// declaration rather than a picture that quietly disagrees with the word
/// beside it.
public enum ToolFamily: String, CaseIterable, Sendable {
  /// The work a caller starts and steers: `dispatch_*`.
  case parent
  /// What a worker says back to whoever started it.
  case child
  /// What can do the work — which backends, which models, which prove out.
  case utility
  /// A configured role: one dispatch with its brief already written.
  case role

  /// What a client renders beside every tool in this family.
  public var icon: ToolIcon {
    ToolIcon(drawing: drawing)
  }

  /// The SVG itself, written out rather than assembled, so what a client renders
  /// is what a person reading this file sees. Each has to be told from the other
  /// three at the size a tool list renders, which is smaller than any of them
  /// was drawn at.
  private var drawing: String {
    switch self {
    // A bar and an arrow leaving it: cowork, and one piece of work sent out.
    // The vertical stroke is what stops it reading as a bare "next" chevron,
    // which is what a client's own affordances already look like.
    case .parent:
      """
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" \
      stroke="#8A8A8E" stroke-width="2" stroke-linecap="round" \
      stroke-linejoin="round"><path d="M4 4v16"/><path d="M9 12h11"/>\
      <path d="M15 7l5 5-5 5"/></svg>
      """
    // The same bar with the arrow coming back to it: the worker talking to
    // whoever started it. Mirrored on purpose — the pair reads as one
    // conversation with a direction.
    case .child:
      """
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" \
      stroke="#8A8A8E" stroke-width="2" stroke-linecap="round" \
      stroke-linejoin="round"><path d="M20 4v16"/><path d="M15 12H4"/>\
      <path d="M9 7l-5 5 5 5"/></svg>
      """
    // Two stacked rows with a light on each: things that can do work, rather
    // than the work. Deliberately nothing like either arrow.
    case .utility:
      """
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" \
      stroke="#8A8A8E" stroke-width="2" stroke-linecap="round" \
      stroke-linejoin="round"><rect x="3" y="4" width="18" height="6" rx="1.5"/>\
      <rect x="3" y="14" width="18" height="6" rx="1.5"/><path d="M7 7h.01"/>\
      <path d="M7 17h.01"/></svg>
      """
    // A bookmark: a dispatch somebody already decided the shape of. It shares
    // the arrow's weight without sharing its outline, because a role IS a
    // dispatch and a reader should not have to be told twice.
    case .role:
      """
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" \
      stroke="#8A8A8E" stroke-width="2" stroke-linecap="round" \
      stroke-linejoin="round"><path d="M6 3h12v18l-6-5-6 5z"/>\
      <path d="M9 8h6"/></svg>
      """
    }
  }
}
