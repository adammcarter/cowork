/// Where a page of output starts when no cursor places it.
///
/// `start` reads forward from the first kept byte; `end` reads the last
/// bytes kept, so a caller reaches the end of a long transcript in one ask
/// rather than paging through it.
public enum OutputAnchor: String, Codable, Sendable {
  case start
  case end
}
