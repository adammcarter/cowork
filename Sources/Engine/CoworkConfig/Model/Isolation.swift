/// `[cli.<id>.isolate]`, as loaded.
public struct Isolation: IsolationDescribing {
  public let variable: String
  public let seed: String
  public init(variable: String, seed: String) {
    self.variable = variable
    self.seed = seed
  }
}
