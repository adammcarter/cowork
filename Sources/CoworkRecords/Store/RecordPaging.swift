import CoworkContract
import Foundation

/// Candidate budget includes nonmatches and damaged entries, so every page progresses.
public protocol RecordPaging: Sendable {
  func candidates(after: RecordKey?, limit: Int) async throws(RecordStoreFailure)
    -> RecordCandidates
  func cursorSecret() async throws(RecordStoreFailure) -> Data
}
