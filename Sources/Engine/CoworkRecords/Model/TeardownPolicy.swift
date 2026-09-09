/// Raw declaration, validated before anything is provisioned. Omission means keep.
public struct TeardownPolicy: Sendable, Codable, Equatable {
  public let command: [String]
  public let on: [String]?
  public init(command: [String], on: [String]? = nil) {
    self.command = command
    self.on = on
  }

  public func includes(_ state: DispatchState) -> Bool {
    (on ?? ["succeeded"]).contains(state.rawValue)
  }
}
