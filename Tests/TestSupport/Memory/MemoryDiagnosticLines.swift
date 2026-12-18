import CoworkMCP

/// Diagnostic lines kept in memory, in the order they were written: the real
/// writer, with a list where stderr would be.
public actor MemoryDiagnosticLines: DiagnosticWriting {
  public private(set) var lines: [String] = []
  /// Each event word, counted where a test can wait on it.
  private nonisolated let tally = Tally()

  public init() {}

  public func write(_ line: String) {
    lines.append(line)
    if let word = Self.word(of: line) {
      tally.add(word)
    }
  }

  /// How many lines carry `word` as their event word.
  public func count(_ word: String) -> Int {
    lines.count { Self.word(of: $0) == word }
  }

  /// Returns once `times` lines have carried `word` as their event word, or
  /// once this task is cancelled.
  public nonisolated func said(
    _ word: String,
    times: Int = 1,
  ) async {
    await tally.reach(word, times)
  }

  private static func word(of line: String) -> String? {
    line.split(separator: " ").dropFirst(2).first.map(String.init)
  }
}
