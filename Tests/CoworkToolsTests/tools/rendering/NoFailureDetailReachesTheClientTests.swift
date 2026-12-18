import CoworkBackends
import CoworkConfig
import CoworkFailures
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("tools.rendering.no-failure-detail-reaches-the-client")
struct NoFailureDetailReachesTheClientTests {
  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.the-catalogue-lists-every-failure-type
  @Test
  func `the catalogue lists every failure type and no other`() {
    let catalogued = Set(FailureCatalogue.all.map(\.typeName))

    #expect(catalogued == Set(ExpectedFailureWords.typeNames))
    #expect(FailureCatalogue.all.count == catalogued.count)
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.the-catalogue-lists-every-failure-type

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.every-case-has-its-word
  @Test(arguments: ExpectedFailureWords.typeNames)
  func `every case says the word listed for it`(typeName: String) throws {
    let expected = try #require(ExpectedFailureWords.all[typeName])
    let samples = try samples(of: typeName, detail: "detail")

    #expect(Set(samples.map(\.caseName)) == Set(expected.keys))
    for sample in samples {
      let listed = try #require(expected[sample.caseName], "\(typeName).\(sample.caseName)")
      #expect(sample.readBack == sample.caseName, "\(typeName).\(sample.caseName)")
      #expect(sample.failure.word.text == listed.word, "\(typeName).\(sample.caseName)")
      #expect(sample.failure.word.kind == listed.kind, "\(typeName).\(sample.caseName)")
    }
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.every-case-has-its-word

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-hostile-detail-stays-in-the-detail
  @Test(arguments: ExpectedFailureWords.typeNames)
  func `a hostile detail stays in the detail and is written escaped on one line`(
    typeName: String,
  ) throws {
    let expected = try #require(ExpectedFailureWords.all[typeName])

    for sample in try samples(of: typeName, detail: Self.hostile) {
      let named = "\(typeName).\(sample.caseName)"
      let line = FailureLine.of(sample.failure)
      #expect(!line.contains("\n") && !line.contains("\u{1B}"), "\(named)")
      #expect(sample.failure.subject?.contains(Self.hostile) != true, "\(named)")
      if try #require(expected[sample.caseName], "\(named)").holdsText {
        #expect(sample.failure.detail?.contains(Self.hostile) == true, "\(named)")
        #expect(line.contains(HostileScalars.escaping(Self.hostile)), "\(named)")
      }
    }
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-hostile-detail-stays-in-the-detail

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-raw-valued-word-is-its-raw-value
  @Test
  func `a failure whose raw value is its word says that raw value`() throws {
    for sample in try samples(of: "RoleFailure", detail: "detail") {
      #expect(sample.failure.word.text == (sample.failure as any Error as? RoleFailure)?.rawValue)
    }
    for sample in try samples(of: "RouteFailure", detail: "detail") {
      #expect(sample.failure.word.text == (sample.failure as any Error as? RouteFailure)?.rawValue)
    }
    for sample in try samples(of: "BackendFailure", detail: "detail") {
      #expect(sample.failure.word.text == (sample.failure as any Error as? BackendFailure)?
        .rawValue)
    }
    for sample in try samples(of: "SessionDriverFailure", detail: "detail") {
      let driver = sample.failure as any Error as? SessionDriverFailure
      #expect(sample.failure.word.text == driver?.rawValue)
    }
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-raw-valued-word-is-its-raw-value

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-passing-wrapper-forwards-the-inner-failure
  @Test
  func `a conversation storage failure says the store's word, subject and detail`() throws {
    let inner = RecordStoreFailure.unreadable(SampleSubjects.dispatch, Self.hostile)

    try expectForwarded(ConversationFailure.storage(inner), inner)
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-passing-wrapper-forwards-the-inner-failure

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.an-engine-wrapper-forwards-the-inner-failure
  @Test
  func `a ledger, launch or environment pass-through says its inner failure's word`() throws {
    let stored = RecordStoreFailure.unwritable(SampleSubjects.dispatch, Self.hostile)
    let credential = CredentialSourceFault.unreadable(path: Self.hostile, reason: "denied")
    let environment = EnvironmentRefusal.invalidVariable(variable: Self.hostile)
    let servers = ToolServerRefusal.notDeclared(Self.hostile)
    let spawn = SpawnFailure.failed(Self.hostile)

    try expectForwarded(LedgerFailure.storage(stored), stored)
    try expectForwarded(EnvironmentRefusal.credentialSource(credential), credential)
    try expectForwarded(LaunchRefusal.invocation(.emptyTask), InvocationRefusal.emptyTask)
    try expectForwarded(LaunchRefusal.environment(environment), environment)
    try expectForwarded(LaunchRefusal.toolServers(servers), servers)
    try expectForwarded(LaunchRefusal.spawn(spawn), spawn)
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.an-engine-wrapper-forwards-the-inner-failure

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-staged-wrapper-keeps-its-own-word
  @Test
  func `a settlement fault keeps its own word and carries the inner word and detail`() throws {
    let stored = RecordStoreFailure.unreadable(SampleSubjects.dispatch, Self.hostile)
    let output = OutputStoreFailure.unwritable(SampleSubjects.dispatch, Self.hostile)
    try expectStaged(SettlementFault.ending(stored), "settlement.ending_unrecorded", stored)
    try expectStaged(SettlementFault.output(output), "settlement.output_unsealed", output)
    try expectStaged(
      SettlementFault.completion(stored),
      "settlement.completion_unrecorded",
      stored,
    )
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-staged-wrapper-keeps-its-own-word

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.no-failure-type-is-left-out
  @Test
  func `every type in Sources that adopts FailureNaming is in the catalogue`() throws {
    let adopters = try adopters(in: PackageRoot.url.appending(path: "Sources"))
    let missing = adopters.subtracting(FailureCatalogue.all.map(\.typeName))

    #expect(adopters.contains("RecordStoreFailure"))
    #expect(missing.isEmpty, "not in the catalogue: \(missing.sorted())")
  }
  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.no-failure-type-is-left-out
}

private extension NoFailureDetailReachesTheClientTests {
  static let hostile = "/home/someone/.cowork/records/x CoworkRecords.RecordStoreFailure "
    + "\u{1B}[31m\nsecond line"

  func samples(
    of typeName: String,
    detail: String,
  ) throws -> [FailureSample] {
    let catalogued = try #require(
      FailureCatalogue.all.first { $0.typeName == typeName },
      "\(typeName) is not in the catalogue",
    )
    return catalogued.samples(detail: detail)
  }

  /// Every type a file under `sources` declares or extends as FailureNaming,
  /// by the name the catalogue gives it: `Outer.Inner` for a nested one.
  func adopters(in sources: URL) throws -> Set<String> {
    let adoption =
      #/(?:struct|enum|class|actor|extension)\s+(?<name>[A-Z][\w.]*)\s*:[^{]*\bFailureNaming\b/#
    let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?
      .compactMap { $0 as? URL }
      .filter { $0.pathExtension == "swift" } ?? []

    var names = Set<String>()
    for file in files {
      let text = try String(contentsOf: file, encoding: .utf8)
      for match in text.matches(of: adoption) {
        names.insert(String(match.output.name))
      }
    }
    return names
  }

  func expectForwarded(
    _ wrapper: any Error,
    _ inner: any Error,
  ) throws {
    let outer = try #require(wrapper as? any FailureNaming)
    let wrapped = try #require(inner as? any FailureNaming)

    #expect(outer.word == wrapped.word)
    #expect(outer.subject == wrapped.subject)
    #expect(outer.detail == wrapped.detail)
  }

  func expectStaged(
    _ wrapper: any Error,
    _ word: String,
    _ inner: any Error,
  ) throws {
    let fault = try #require(wrapper as? any FailureNaming)
    let wrapped = try #require(inner as? any FailureNaming)

    #expect(fault.word.text == word)
    #expect(fault.word.kind == .fault)
    #expect(fault.subject == wrapped.subject)
    #expect(fault.detail?.contains(wrapped.word.text) == true)
    #expect(fault.detail?.contains(Self.hostile) == true)
  }
}
