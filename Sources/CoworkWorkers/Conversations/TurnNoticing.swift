import CoworkContract
import CoworkRecords

/// A turn's output and awaiting phase have both been persisted.
public protocol TurnNoticing: Sendable {
  func awaitingInput(_ id: DispatchID, turn: Int) async
}
