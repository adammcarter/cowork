import CoworkRecords
import CoworkWorkers
import Foundation

/// `ProcessSpawning` that answers every spawn as `printf` would have: its
/// first argument is the format, each `%s` in it takes the next argument, and
/// it ends at once with status 0. No program is started.
///
/// A configured row naming a printf-shaped worker reaches this unchanged, so a
/// test proves what the daemon hands the row and what it keeps of the answer
/// without a child process.
public actor MockPrintingSpawner: ProcessSpawning {
  /// Every spawn asked for, in order.
  public private(set) var specs: [ProcessSpec] = []

  private let clock = ManualClock()

  public init() {}

  public func spawn(_ spec: ProcessSpec) async throws(SpawnFailure) -> any ProcessHandle {
    specs.append(spec)
    let printed = Self.printf(spec.arguments)
    return MockHandle(
      pid: Int32(2000 + specs.count),
      script: MockSpawner.Script(stdout: Data(printed.utf8)),
      clock: clock,
    )
  }

  /// The first argument with each `%s` replaced by the next argument in turn,
  /// and `%%` by a single percent sign.
  static func printf(_ arguments: [String]) -> String {
    guard let format = arguments.first else { return "" }
    var rest = arguments.dropFirst()
    var printed = ""
    var characters = format.makeIterator()
    while let character = characters.next() {
      guard character == "%" else {
        printed.append(character)
        continue
      }
      switch characters.next() {
      case "s":
        printed += rest.popFirst() ?? ""
      case "%":
        printed.append("%")
      case let other:
        printed.append("%")
        other.map { printed.append($0) }
      }
    }
    return printed
  }
}
