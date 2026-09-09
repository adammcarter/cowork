import Foundation

/// Compatibility bytes carry no native settlement or worker authority.
public protocol LegacyOutputReading: Sendable {
  func read(_ stream: WorkerStream, of id: DispatchID) async throws -> Data
}
