import CoworkConfig
import CoworkContract
import CoworkRecords
import Foundation

/// Owns a dispatch's private home from launch through completion cleanup.
public protocol IsolatedHomeProviding: Sendable {
  func prepare(_ selection: any IsolationDescribing, for id: DispatchID) async throws -> String
  func inherit(_ home: IsolatedHomeLease, for id: DispatchID) async throws -> String
  func lease(for id: DispatchID) async -> IsolatedHomeLease?
  func reclaim(_ home: IsolatedHomeLease) async throws
  func remove(for id: DispatchID) async throws
}

public func isolatedHomes(root: URL?) -> any IsolatedHomeProviding {
  FileIsolatedHomes(root: root)
}
