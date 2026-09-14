/// A channel kept beside a dispatch's record.
///
/// Two of them are pipes the worker writes: `stdout` and `stderr`. The third is
/// not a pipe at all — `transcript` is what the worker said on its way to the
/// answer, kept for a row whose stdout is being read by an extractor and would
/// otherwise survive only as its verdict.
///
/// They are one enum because they are one store: the same live ceilings, the
/// same seal, the same retention sweep and the same paging serve all three, and
/// a second store with its own controls is what Decision 11 refused.
///
/// `transcript` is never the stream of a process event. The pipe readers only
/// ever name the two they read; this case is a destination, chosen after the
/// bytes are in hand.
public enum WorkerStream: String, Equatable, Sendable, Codable, CaseIterable {
  case stdout
  case stderr
  case transcript

  /// The channels a worker's own process writes.
  ///
  /// Separate from `allCases` because two questions look alike and are not:
  /// what is kept beside a record, and what a child process has a file
  /// descriptor for. The transcript is kept but nothing writes to it directly,
  /// so the bytes one dispatch commits up front and the descriptors handed to a
  /// detached child are counted over these and not over it. A detached row has
  /// no extractor and therefore no transcript at all.
  public static let pipes: [WorkerStream] = [.stdout, .stderr]
}
