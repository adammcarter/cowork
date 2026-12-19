/// Counts what is still sitting unread at the far side of a worker's stdin.
///
/// The one fact that says whether a worker read its task: not whether cowork's
/// write finished, which a pipe buffer lets happen whether or not anyone reads.
protocol InputBacklogMeasuring: Sendable {
  /// Bytes written to stdin that nothing has read yet, or nil when they cannot
  /// be counted. Once released, the last count stands.
  func unreadBytes() async -> Int?
  /// Counts one last time, then lets go of whatever the count needed. Asked
  /// once cowork has closed its write side, so nothing more can arrive.
  func release() async -> Int?
}
