import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

// @use-case:tools.child.child-finish-records-report#code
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
        "needs_input",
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
    else { throw ToolFailure(.finishTooLarge, "finish report exceeds journal text ceiling") }
    guard let state = DispatchState(rawValue: outcome)
    else { throw ToolFailure(.finishOutcomeInvalid, "invalid outcome") }
    let declaration = DeclaredOutcome(
      outcome: state,
      summary: summary,
      deliverables: deliverables.map {
        DeclaredDeliverable(name: $0["name"].string ?? "", detail: $0["detail"].string ?? "")
      },
    )
    let result = try await context.ask { .declare(request: $0, id: id, report: declaration) }
    guard case let .conversation(journal) = result else { return WriteResult.refusal(result) }
    if journal.phase == .running {
      _ = try await context.conversation(
        .awaitTurn(journal.turn),
        id: id,
      )
    }
    return ToolResult(fields: [
      "recorded": true,
      "settled": false,
      "declared": true,
      "outcome": .string(outcome),
    ])
  }

  private static func reportDeliverables(_ arguments: ReadArguments) throws -> [JSON] {
    guard let list = arguments.values["deliverables"]?.array,
          list.count <= 32
    else { throw ToolFailure(
      .finishDeliverablesInvalid,
      "deliverables must be an array of at most 32 entries",
    ) }
    for item in list {
      guard let fields = item.object, Set(fields.keys) == [
        "name",
        "detail",
      ],
        fields["name"]?.string != nil,
        fields["detail"]?.string != nil
      else {
        throw ToolFailure(
          .finishDeliverableInvalid,
          "deliverable must be an object with exactly name and detail strings",
        )
      }
    }
    return list
  }
}

// @use-case:end tools.child.child-finish-records-report#code
