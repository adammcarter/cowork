import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

enum ChildFinishAnswer {
  static func call(_ arguments: ReadArguments, context: WriteContext) async throws -> ToolResult {
    let id = try context.childID()
    let outcome = try WriteArguments.choice(
      arguments,
      "outcome",
      allowed: [
        "succeeded",
        "failed",
        "blocked",
      ],
    )
    let summary = try WriteArguments.text(arguments, "summary")
    let deliverables = try reportDeliverables(arguments)
    let report: JSON = [
      "outcome": .string(outcome),
      "summary": .string(summary),
      "deliverables": .array(deliverables),
    ]
    let bytes = try report.bytes()
    guard bytes.count <= 65536
    else { throw ToolFailure(message: "finish report exceeds journal text ceiling") }
    let journal = try await context.conversation(
      .message(String(decoding: bytes, as: UTF8.self)),
      id: id,
    )
    if journal.phase == .running {
      _ = try await context.conversation(
        .awaitTurn(journal.turn),
        id: id,
      )
    }
    return ToolResult(fields: [
      "recorded": true,
      "settled": false,
      "outcome": .string(outcome),
    ])
  }

  private static func reportDeliverables(_ arguments: ReadArguments) throws -> [JSON] {
    guard let list = arguments.values["deliverables"]?.array,
          list.count <= 32
    else { throw ToolFailure(message: "deliverables must be an array of at most 32 entries") }
    for item in list {
      guard let fields = item.object, Set(fields.keys) == [
        "name",
        "detail",
      ],
        fields["name"]?.string != nil,
        fields["detail"]?.string != nil
      else {
        throw ToolFailure(message: "deliverable requires exactly name and detail strings")
      }
    }
    return list
  }
}
