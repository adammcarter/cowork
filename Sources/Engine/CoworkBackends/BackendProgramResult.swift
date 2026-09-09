import Foundation

public struct BackendProgramResult: Sendable {
  public let output: Data
  public let ending: String
  public init(output: Data, ending: String) {
    self.output = output
    self.ending = ending
  }
}
