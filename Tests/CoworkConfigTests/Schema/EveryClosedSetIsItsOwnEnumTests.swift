import CoworkContract
import Testing
@testable import CoworkConfig

/// A closed set in the schema and the enum the loader turns it into are the
/// same set, because they are the same declaration.
///
/// They used to be two: a literal list of strings in the schema, and an enum in
/// the model. Nothing held them together, so a case added to one and not the
/// other was a silent disagreement — a value the code could produce but no file
/// was allowed to name, or worse, a value a file could name that no branch
/// handled. These tests fail the moment the two drift.
@Suite("config.schema.every_closed_set_is_its_own_enum")
struct EveryClosedSetIsItsOwnEnumTests {
  let schema = SchemaV1()

  @Test func `every wire format the code knows is one a file may name`() {
    #expect(schema.key(at: "provider.kind")?.type == .oneOf(ProviderKind.allCases.map(\.rawValue)))
  }

  @Test func `every attachment the code knows is one a file may name`() {
    let attachments = Attachment.allCases.map(\.rawValue)
    #expect(schema.key(at: "general.workers.attachment")?.type == .oneOf(attachments))
    #expect(schema.key(at: "cli.workers")?.type == .oneOf(attachments))
  }

  @Test func `every launch choice the code knows is one a file may name`() {
    #expect(schema.key(at: "cli.approval")?.type
      == .oneOf(ApprovalPosture.allCases.map(\.rawValue)))
    #expect(schema.key(at: "cli.task_delivery")?.type
      == .oneOf(TaskDelivery.allCases.map(\.rawValue)))
    #expect(schema.key(at: "cli.output")?.type == .oneOf(OutputMode.allCases.map(\.rawValue)))
    #expect(schema.key(at: "cli.verdict")?.type == .oneOf(VerdictRule.allCases.map(\.rawValue)))
  }

  @Test func `every subtable choice the code knows is one a file may name`() {
    #expect(schema.key(at: "cli.mcp_file_format")?.type
      == .oneOf(ToolServerFileFormat.allCases.map(\.rawValue)))
    #expect(schema.key(at: "cli.mcp_variable_format")?.type
      == .oneOf(ToolServerVariableFormat.allCases.map(\.rawValue)))
    #expect(schema.key(at: "cli.models.source")?.type
      == .oneOf(ModelListSource.allCases.map(\.rawValue)))
    #expect(schema.key(at: "cli.session.protocol")?.type
      == .oneOf(SessionProtocol.allCases.map(\.rawValue)))
  }

  /// Every closed set in the schema is one of the enums above. A `oneOf` that
  /// belongs to no enum is a list of strings nothing holds to account, which is
  /// the shape this suite exists to stop coming back.
  @Test func `no closed set in the schema is a bare list of strings`() {
    let known: Set<[String]> = [
      ProviderKind.allCases.map(\.rawValue),
      Attachment.allCases.map(\.rawValue),
      ApprovalPosture.allCases.map(\.rawValue),
      TaskDelivery.allCases.map(\.rawValue),
      OutputMode.allCases.map(\.rawValue),
      VerdictRule.allCases.map(\.rawValue),
      ToolServerFileFormat.allCases.map(\.rawValue),
      ToolServerVariableFormat.allCases.map(\.rawValue),
      ModelListSource.allCases.map(\.rawValue),
      SessionProtocol.allCases.map(\.rawValue),
    ]
    for key in schema.allKeys {
      guard case let .oneOf(values) = key.value.type else { continue }
      #expect(known.contains(values), "\(key.path) is a closed set no enum owns")
    }
  }
}
