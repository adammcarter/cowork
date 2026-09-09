import Foundation

/// Completion authority independent of capture. A journal polls; a wire driver consumes stdout.
public protocol SessionResultReading: Sendable {
  var pollsResults: Bool { get }
  func poll(turn: Int) async throws -> SessionTurnResult?
  func receive(_ bytes: Data, current: any ProcessHandle) async throws -> SessionTurnResult?
}

public extension SessionResultReading {
  var pollsResults: Bool {
    false
  }

  func poll(turn _: Int) async throws -> SessionTurnResult? {
    nil
  }

  func receive(_: Data, current _: any ProcessHandle) async throws -> SessionTurnResult? {
    nil
  }
}
