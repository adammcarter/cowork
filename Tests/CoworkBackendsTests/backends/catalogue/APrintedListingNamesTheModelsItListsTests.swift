import CoworkBackends
import CoworkConfig
import CoworkContract
import Testing
import TestSupport

@Suite("backends.catalogue.a-printed-listing-names-the-models-it-lists")
struct APrintedListingNamesTheModelsItListsTests {
  // @use-case:backends.catalogue.a-printed-listing-names-the-models-it-lists#unit-tests.each-listed-line-is-a-model
  @Test func `each id, described id and bulleted id is one model, in order`() async throws {
    let row = try await listing(Self.listed)

    #expect(row.models.map(\.id) == [
      "plain-model",
      "vendor/family/model-2.5",
      "described-model",
      "starred-model",
      "dashed-model",
    ])
    #expect(row.transcript == Self.listed.components(separatedBy: "\n").dropLast())
  }

  // @use-case:end backends.catalogue.a-printed-listing-names-the-models-it-lists#unit-tests.each-listed-line-is-a-model

  // @use-case:backends.catalogue.a-printed-listing-names-the-models-it-lists#unit-tests.the-default-is-named
  @Test(arguments: [
    "first-model\nchosen-model - Chosen (default)\n",
    "  - first-model\n  * chosen-model (default)\n",
  ])
  func `a line marked default names the default model`(text: String) async throws {
    let row = try await listing(text)

    #expect(row.defaultModel == "chosen-model")
    #expect(row.models.map(\.id) == ["first-model", "chosen-model"])
  }

  // @use-case:end backends.catalogue.a-printed-listing-names-the-models-it-lists#unit-tests.the-default-is-named

  // @use-case:backends.catalogue.a-printed-listing-names-the-models-it-lists#unit-tests.prose-is-never-a-model
  @Test(arguments: [
    "Available models\n",
    "Available models:\n",
    "You are signed in with example.invalid.\n",
    "Default model: some-model\n",
    "\n\n",
    "Tip: run with --help\n",
  ])
  func `headings, prose and blank lines stay in the transcript only`(text: String) async throws {
    let row = try await listing(text)

    #expect(row.models.isEmpty)
    #expect(row.defaultModel == nil)
    #expect(row.transcript?.isEmpty == false)
  }

  // @use-case:end backends.catalogue.a-printed-listing-names-the-models-it-lists#unit-tests.prose-is-never-a-model

  // @use-case:backends.catalogue.a-printed-listing-names-the-models-it-lists#unit-tests.each-id-once
  @Test func `an id listed twice is offered once`() async throws {
    let row = try await listing("same-model\n* same-model\n")

    #expect(row.models.map(\.id) == ["same-model"])
  }

  // @use-case:end backends.catalogue.a-printed-listing-names-the-models-it-lists#unit-tests.each-id-once

  // @use-case:backends.catalogue.a-printed-listing-names-the-models-it-lists#unit-tests.only-admitted-models
  @Test func `a row restricted by allowed models offers only those`() async throws {
    var cli = BackendFixtures.cli()
    cli.allowedModels = ["kept-model"]

    let row = try await listing(
      "kept-model\ndropped-model\n",
      configuration: BackendFixtures.config(cli: cli),
    )

    #expect(row.models.map(\.id) == ["kept-model"])
  }
  // @use-case:end backends.catalogue.a-printed-listing-names-the-models-it-lists#unit-tests.only-admitted-models
}

private extension APrintedListingNamesTheModelsItListsTests {
  static let listed = """
  Available models

  plain-model
  vendor/family/model-2.5
  described-model - A Described Model
    * starred-model
    - dashed-model

  """

  func listing(
    _ text: String,
    configuration: Configuration = BackendFixtures.config(),
  ) async throws -> BackendCatalogue {
    let runner = MockBackendProgram { _ in BackendFixtures.reply(text) }
    let rows = try await BackendFixtures.service(programs: runner).models(
      configuration,
      backend: "c",
    )
    return try #require(rows.first)
  }
}
