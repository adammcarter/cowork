//: @use-case:files.status.a_refusal_names_the_path_and_rule_never_the_contents#code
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

//: @use-case:end files.status.a_refusal_names_the_path_and_rule_never_the_contents#code
