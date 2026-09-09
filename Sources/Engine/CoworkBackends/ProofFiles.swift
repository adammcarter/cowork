import Foundation

/// Private workspace lifecycle and bounded, regular-file-only reads that never follow links.
public protocol ProofFiles: Sendable {
  func create() async throws -> String
  func read(_ path: String, bytes: Int) async throws -> Data?
  func remove(_ path: String) async throws
}
