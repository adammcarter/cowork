// @use-case:files.status.a-refusal-names-the-path-and-rule-never-the-contents#code
/// A filesystem refusal names the path and rule, never the file's contents.
public struct FileAccessFailure: Error, CustomStringConvertible {
  public let path: String
  public let reason: String

  public init(path: String, reason: String) {
    self.path = path
    self.reason = reason
  }

  public var description: String {
    "\(path): \(reason)"
  }
}

// @use-case:end files.status.a-refusal-names-the-path-and-rule-never-the-contents#code
