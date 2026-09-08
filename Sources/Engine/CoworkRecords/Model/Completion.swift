import Foundation

/// Durable evidence that settlement discharged its obligations. Unknown process
/// evidence is explicit; an ending alone never supplies it. Output has been
/// sealed and the recorded launch-file manifest reconciled before this is written.
public struct Completion: Equatable, Codable, Sendable {
  public let at: Date
  public let processObserved: Bool
  public let notes: [String]

  public init(at: Date, processObserved: Bool, notes: [String] = []) {
    self.at = at
    self.processObserved = processObserved
    self.notes = notes
  }
}
