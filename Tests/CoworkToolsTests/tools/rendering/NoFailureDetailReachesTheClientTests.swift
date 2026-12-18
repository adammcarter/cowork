import CoworkConfig
import CoworkFailures
import CoworkRecords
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
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-raw-valued-word-is-its-raw-value

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-passing-wrapper-forwards-the-inner-failure
  @Test
  func `a conversation storage failure says the store's word, subject and detail`() throws {
    let inner = RecordStoreFailure.unreadable(SampleSubjects.dispatch, Self.hostile)

    try expectForwarded(ConversationFailure.storage(inner), inner)
  }
  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-passing-wrapper-forwards-the-inner-failure
}

private extension NoFailureDetailReachesTheClientTests {
  static let hostile = "/Users/someone/.cowork/records/x CoworkRecords.RecordStoreFailure "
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
}
