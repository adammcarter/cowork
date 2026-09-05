/// `[cli.<id>.isolate]`: a throwaway home for a program that writes state.
public protocol IsolationDescribing: Sendable {
  var variable: String { get }
  var seed: String { get }
}
