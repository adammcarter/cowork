/// `[cli.<id>.isolate]`: a throwaway home for a program that writes state.
public protocol IsolationDescribing: Sendable {
  var variable: String { get }
  var seed: String { get }
  /// Further variables, each given an empty directory of its own inside the home.
  var also: [String] { get }
}

public extension IsolationDescribing {
  var also: [String] {
    []
  }
}
