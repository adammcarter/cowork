import Testing

/// A behaviour that is named but not yet tested. It fails on purpose: an empty
/// body passes, and a passing test for a behaviour nobody has written is how
/// undone work disappears into a green suite.
func unimplemented(
    _ comment: Comment = "named, but no test yet",
    sourceLocation: SourceLocation = #_sourceLocation
) {
    Issue.record(comment, sourceLocation: sourceLocation)
}
