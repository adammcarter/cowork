import Foundation

/// Durable evidence that settlement discharged its obligations. Unknown process
/// evidence is explicit; an ending alone never supplies it. Output has been
/// sealed and the recorded launch-file manifest reconciled before this is written.
public struct Completion: Equatable, Codable, Sendable {
  public let at: Date
  public let processObserved: Bool
  /// What the survivor survey earned at this ending. Optional because a record
  /// written before containment existed proves nothing about it, and absence
  /// reads as `unchecked` rather than borrowing `clean`.
  public let containment: Containment?
  public let notes: [String]

  public init(
    at: Date,
    processObserved: Bool,
    containment: Containment? = nil,
    notes: [String] = [],
  ) {
    self.at = at
    self.processObserved = processObserved
    self.containment = containment
    self.notes = notes
  }
}
