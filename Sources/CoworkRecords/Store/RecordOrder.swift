import Foundation

/// Compatibility projection for records written before the immutable ordering sidecar.
struct RecordOrder: Decodable {
  let startedAt: Date
}
