public extension Record {
  /// Continuation, established after the run by comparing the handle that came
  /// back with the one cowork sent — and never assumed.
  ///
  /// The order of the two tests is the design's and not a convenience. The
  /// comparison is asked FIRST, so "a different handle came back" and "no
  /// handle came back" stay the plain `unwitnessed` they are; the forfeited
  /// word is for the case where the equality held and was not cowork's to
  /// believe.
  ///
  /// `nil` for a dispatch that began a chain rather than continuing one: there
  /// is nothing it attempted to continue, so there is nothing to be right or
  /// wrong about. A `succeeded` ending never stands in for this.
  var continuationVerdict: ContinuationVerdict? {
    guard let attempt = launchFacts?.continuationAttempt else { return nil }
    guard let returned = continuation, returned == attempt.handleSent else { return .unwitnessed }
    return launchFacts?.continuationWitness == .forfeited ? .forfeited : .continued
  }
}
