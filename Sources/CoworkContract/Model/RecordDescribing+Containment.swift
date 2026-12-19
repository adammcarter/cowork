public extension RecordDescribing {
  /// The containment answer a reader is owed, derived from what is stored and
  /// never from the ending state.
  ///
  /// A live dispatch is `pending` — the question is open. A settled one carries
  /// whatever its survey earned. A settled one with nothing recorded says
  /// `unchecked`: no survey ran, or settlement faulted before it could be
  /// written down. Absence never becomes `clean`.
  var containment: Containment {
    if let recorded = completion?.containment {
      return recorded
    }
    return ending == nil ? .pending : .unchecked
  }
}
