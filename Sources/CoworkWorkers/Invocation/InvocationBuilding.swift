import CoworkConfig
import CoworkContract

/// Turns a row and a request into the exact invocation: the program, its
/// arguments, where it starts and what it is fed. Pure: nothing is started,
/// nothing is written. The launcher does that with what this says.
public protocol InvocationBuilding: Sendable {
  func build(
    _ row: any CLIDescribing, for request: InvocationRequest,
  ) throws(InvocationRefusal) -> Invocation
}
