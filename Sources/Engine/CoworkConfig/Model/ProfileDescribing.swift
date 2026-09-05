/// One `[profile.<id>]` row: a named selection of what may be dispatched.
public protocol ProfileDescribing: Sendable {
  var clis: [String] { get }
  var providers: [String] { get }
  var models: [String] { get }
  var cliModels: [String: [String]] { get }
}
