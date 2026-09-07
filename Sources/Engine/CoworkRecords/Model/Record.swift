import Foundation

/// One dispatch, as stored.
public struct Record: RecordDescribing, Equatable, Codable {
  public let id: DispatchID
  public let backend: String
  public let intent: String
  public let origin: Origin
  public let startedAt: Date
  public var continuation: String?
  public var ending: Ending?

  public init(
    id: DispatchID,
    backend: String,
    intent: String,
    origin: Origin,
    startedAt: Date,
    continuation: String? = nil,
    ending: Ending? = nil,
  ) {
    self.id = id
    self.backend = backend
    self.intent = intent
    self.origin = origin
    self.startedAt = startedAt
    self.continuation = continuation
    self.ending = ending
  }
}
