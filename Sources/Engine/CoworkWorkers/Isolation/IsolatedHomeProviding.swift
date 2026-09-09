import CoworkConfig
import CoworkRecords

/// Owns a dispatch's private home from launch through completion cleanup.
public protocol IsolatedHomeProviding: Sendable {
  func prepare(_ selection: any IsolationDescribing, for id: DispatchID) async throws -> String
  func remove(for id: DispatchID) async throws
}
