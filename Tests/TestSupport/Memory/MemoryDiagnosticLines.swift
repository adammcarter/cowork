import CoworkMCP

/// Diagnostic lines kept in memory, in the order they were written: the real
/// writer, with a list where stderr would be.
public actor MemoryDiagnosticLines: DiagnosticWriting {
  public private(set) var lines: [String] = []

  public init() {}

  public func write(_ line: String) {
    lines.append(line)
  }

  /// How many lines carry `word` as their event word.
  public func count(_ word: String) -> Int {
    lines.count { $0.split(separator: " ").dropFirst(2).first.map(String.init) == word }
  }
}
