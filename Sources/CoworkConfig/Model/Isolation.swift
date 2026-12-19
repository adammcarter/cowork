/// `[cli.<id>.isolate]`, as loaded.
public struct Isolation: IsolationDescribing {
  public let variable: String
  public let seed: String
  public let also: [String]
  public init(variable: String, seed: String, also: [String] = []) {
    self.variable = variable
    self.seed = seed
    self.also = also
  }
}
