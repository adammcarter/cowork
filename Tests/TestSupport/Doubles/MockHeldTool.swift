import CoworkToolKit

/// A tool whose call does not come back on its own: it holds until it is
/// cancelled or released. It counts the calls it was given.
public actor MockHeldTool: ToolHandling {
  public private(set) var started = 0
  private nonisolated let tally = Tally()

  public init() {}

  public nonisolated var name: String {
    "held"
  }

  public nonisolated var schema: JSON {
    ["name": "held", "inputSchema": ["type": "object"]]
  }

  public func call(arguments _: JSON) async -> ToolResult {
    started += 1
    tally.add("started")
    await tally.reach("released", 1)
    return ToolResult(fields: ["held": true])
  }

  /// Returns once the tool has been called `times` times, or once this task
  /// is cancelled.
  public nonisolated func called(times: Int) async {
    await tally.reach("started", times)
  }

  /// Lets every held call answer.
  public nonisolated func release() {
    tally.add("released")
  }
}
