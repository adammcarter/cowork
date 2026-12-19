import CoworkContract
import Foundation
import Testing
@testable import CoworkConfig

/// Cowork cannot read a program's flags and tell whether the worker will be
/// asked before it acts. So the row says, and a row that does not say is
/// refused rather than given a posture nobody chose.
@Suite("config.loading.every-cli-row-declares-its-approval-posture")
struct EveryCliRowDeclaresItsApprovalPostureTests {
  let loader: any ConfigurationLoading = V1Loader()
  let reader: any DocumentReading = TOMLDocumentReader()

  // @use-case:config.loading.every-cli-row-declares-its-approval-posture#unit-tests.each-posture-in-the-closed-set-loads-as-itself
  @Test(arguments: [
    ("auto", ApprovalPosture.auto),
    ("allow_list", ApprovalPosture.allowList),
    ("bypass", ApprovalPosture.bypass),
  ])
  func `each posture in the closed set loads as itself`(
    _ word: String, _ posture: ApprovalPosture,
  ) throws {
    let outcome = loader.load(Self.document(approval: .string(word)))
    let row = try #require(outcome.configuration?.clis["c"], "\(outcome.refusals)")
    #expect(row.approval == posture)
  }

  // @use-case:end config.loading.every-cli-row-declares-its-approval-posture#unit-tests.each-posture-in-the-closed-set-loads-as-itself

  // @use-case:config.loading.every-cli-row-declares-its-approval-posture#unit-tests.a-row-with-no-approval-is-refused-by-its-own-path-with-no-posture-invented
  @Test func `a row with no approval is refused by its own path, with no posture invented`() {
    let outcome = loader.load(Self.document(approval: nil))
    #expect(outcome.configuration == nil)
    #expect(outcome.refusals.contains(.mustDeclare(
      at: "cli.c.approval",
      allowed: ["auto", "allow_list", "bypass"],
    )))
  }

  // @use-case:end config.loading.every-cli-row-declares-its-approval-posture#unit-tests.a-row-with-no-approval-is-refused-by-its-own-path-with-no-posture-invented

  // @use-case:config.loading.every-cli-row-declares-its-approval-posture#unit-tests.a-posture-outside-the-closed-set-is-refused-by-name
  @Test func `a posture outside the closed set is refused by name`() {
    let outcome = loader.load(Self.document(approval: .string("yolo")))
    #expect(outcome.configuration == nil)
    #expect(outcome.refusals.contains(.notOneOf(
      at: "cli.c.approval",
      found: "yolo",
      allowed: ["auto", "allow_list", "bypass"],
    )))
  }

  // @use-case:end config.loading.every-cli-row-declares-its-approval-posture#unit-tests.a-posture-outside-the-closed-set-is-refused-by-name

  // @use-case:config.loading.every-cli-row-declares-its-approval-posture#unit-tests.a-row-without-a-posture-is-told-what-to-add-never-given-a-value
  @Test func `a row without a posture is told what to add, never given a value`() throws {
    let document = try reader.read("""
    schema = 1

    [cli.worker]
    executable = "/bin/cat"
    args = []
    task_delivery = "stdin_raw"
    """)
    let outcome = loader.load(document)
    #expect(outcome.configuration == nil)
    let refusal = try #require(outcome.refusals.first { $0.path == "cli.worker.approval" })
    #expect(refusal == .mustDeclare(
      at: "cli.worker.approval",
      allowed: ["auto", "allow_list", "bypass"],
    ))
    #expect(refusal.message.contains("`auto`"))
    #expect(refusal.message.contains("`allow_list`"))
    #expect(refusal.message.contains("`bypass`"))
  }

  // @use-case:end config.loading.every-cli-row-declares-its-approval-posture#unit-tests.a-row-without-a-posture-is-told-what-to-add-never-given-a-value

  // @use-case:config.loading.every-cli-row-declares-its-approval-posture#unit-tests.a-row-that-declares-it-loads-with-output-and-verdict-defaulted
  @Test func `a row that declares it loads, with output and verdict defaulted`() throws {
    let document = try reader.read("""
    schema = 1

    [cli.worker]
    executable = "/bin/cat"
    args = []
    task_delivery = "stdin_raw"
    approval = "allow_list"
    """)
    let row = try #require(loader.load(document).configuration?.clis["worker"])
    #expect(row.approval == .allowList)
    #expect(row.output == .raw)
    #expect(row.verdict == .exitCode)
  }

  // @use-case:end config.loading.every-cli-row-declares-its-approval-posture#unit-tests.a-row-that-declares-it-loads-with-output-and-verdict-defaulted

  // @use-case:config.loading.every-cli-row-declares-its-approval-posture#unit-tests.every-undeclared-row-earns-its-own-refusal
  @Test func `every undeclared row earns its own refusal`() {
    var rows: [String: ConfigValue] = [:]
    for name in ["a", "b", "c"] {
      rows[name] = .table(Self.row(approval: nil))
    }
    let outcome = loader.load(["schema": .integer(1), "cli": .table(rows)])
    for name in ["a", "b", "c"] {
      #expect(outcome.refusals.contains(.mustDeclare(
        at: "cli.\(name).approval",
        allowed: ["auto", "allow_list", "bypass"],
      )))
    }
  }

  // @use-case:end config.loading.every-cli-row-declares-its-approval-posture#unit-tests.every-undeclared-row-earns-its-own-refusal

  // @use-case:config.loading.every-cli-row-declares-its-approval-posture#unit-tests.repeated-loads-of-one-document-agree
  @Test func `repeated loads of one document agree`() {
    let document = Self.document(approval: .string("bypass"))
    let postures = (0 ..< 32).map { _ in loader.load(document).configuration?.clis["c"]?.approval }
    #expect(Set(postures.map { $0?.rawValue ?? "" }) == ["bypass"])
  }
  // @use-case:end config.loading.every-cli-row-declares-its-approval-posture#unit-tests.repeated-loads-of-one-document-agree
}

// MARK: - Helpers

private extension EveryCliRowDeclaresItsApprovalPostureTests {
  static func row(approval: ConfigValue?) -> [String: ConfigValue] {
    var row: [String: ConfigValue] = [
      "executable": .string("/bin/c"),
      "args": .array([.string("{task}")]),
      "task_delivery": .string("argv"),
      "output": .string("raw"),
      "verdict": .string("exit_code"),
    ]
    row["approval"] = approval
    return row
  }

  static func document(approval: ConfigValue?) -> [String: ConfigValue] {
    ["schema": .integer(1), "cli": .table(["c": .table(row(approval: approval))])]
  }
}
