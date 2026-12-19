import CoworkBackends
import CoworkConfig
import CoworkWorkers
import Foundation
import Testing
import TestSupport

/// A row's listing gets the row's isolation, as a dispatch would, on
/// directories made for the listing alone and removed when it ends.
@Suite("backends.catalogue.a-listing-runs-in-the-rows-own-isolated-homes")
struct AListingRunsInTheRowsOwnIsolatedHomesTests {
  // @use-case:backends.catalogue.a-listing-runs-in-the-rows-own-isolated-homes#unit-tests.each-isolated-variable-names-an-empty-directory
  @Test func `the listing gets each isolated variable on its own empty directory`(
  ) async throws {
    var row = Self.isolatedRow()
    row.environment = ["TEST_DATA": "/somewhere/else"]
    let runner = MockBackendProgram { spec in
      BackendFixtures.reply(Self.describe(spec.environment, ["TEST_HOME", "TEST_DATA"]))
    }

    let rows = try await BackendFixtures.service(programs: runner)
      .models(BackendFixtures.config(cli: row), backend: "c")

    #expect(rows.first?.transcript == ["TEST_HOME empty", "TEST_DATA empty"])
    let environment = try #require(await runner.specs.first).environment
    #expect(environment["TEST_HOME"] != environment["TEST_DATA"])
    #expect(environment["TEST_DATA"] != "/somewhere/else")
  }

  // @use-case:end backends.catalogue.a-listing-runs-in-the-rows-own-isolated-homes#unit-tests.each-isolated-variable-names-an-empty-directory

  // @use-case:backends.catalogue.a-listing-runs-in-the-rows-own-isolated-homes#unit-tests.the-directories-are-gone-once-it-ends
  @Test(arguments: ["exit:0", "exit:7"])
  func `the listing's directories are gone once it ends`(_ ending: String) async throws {
    let runner = MockBackendProgram { _ in BackendFixtures.reply("model", ending: ending) }

    _ = try await BackendFixtures.service(programs: runner)
      .models(BackendFixtures.config(cli: Self.isolatedRow()), backend: "c")

    let environment = try #require(await runner.specs.first).environment
    for variable in ["TEST_HOME", "TEST_DATA"] {
      let directory = try #require(environment[variable])
      #expect(!FileManager.default.fileExists(atPath: directory))
    }
  }

  // @use-case:end backends.catalogue.a-listing-runs-in-the-rows-own-isolated-homes#unit-tests.the-directories-are-gone-once-it-ends

  // @use-case:backends.catalogue.a-listing-runs-in-the-rows-own-isolated-homes#unit-tests.the-shipped-opencode-row-lists-standalone-in-its-homes
  @Test func `the shipped opencode row lists standalone, in its own homes`() async throws {
    let row = try Self.templateRow()
    let runner = MockBackendProgram { spec in
      BackendFixtures.reply(Self.describe(spec.environment, Self.opencodeHomes))
    }
    let configuration = Configuration(
      schemaVersion: 1,
      general: General(attachment: .detached),
      clis: ["opencode": row],
    )

    let rows = try await BackendFixtures.service(programs: runner)
      .models(configuration, backend: "opencode")

    let spec = try #require(await runner.specs.first)
    #expect(spec.arguments.contains("--standalone"))
    #expect(rows.first?.transcript == Self.opencodeHomes.map { $0 + " empty" })
  }

  // @use-case:end backends.catalogue.a-listing-runs-in-the-rows-own-isolated-homes#unit-tests.the-shipped-opencode-row-lists-standalone-in-its-homes

  // @use-case:backends.catalogue.a-listing-runs-in-the-rows-own-isolated-homes#unit-tests.the-listing-gets-the-rows-base
  @Test func `the listing gets the row's base in its carrier variable, with no servers`(
  ) async throws {
    var row = BackendFixtures.cli()
    row.mcpVariable = "HARNESS_CONFIG_CONTENT"
    row.mcpVariableFormat = .mcpLocalServersJSON
    row.mcpVariableBase = Self.base
    let runner = MockBackendProgram { _ in BackendFixtures.reply("model") }

    _ = try await BackendFixtures.service(programs: runner)
      .models(BackendFixtures.config(cli: row), backend: "c")

    let environment = try #require(await runner.specs.first).environment
    #expect(environment["HARNESS_CONFIG_CONTENT"] == Self.base)
  }

  // @use-case:end backends.catalogue.a-listing-runs-in-the-rows-own-isolated-homes#unit-tests.the-listing-gets-the-rows-base

  // @use-case:backends.catalogue.a-listing-runs-in-the-rows-own-isolated-homes#unit-tests.a-row-without-isolation-lists-as-before
  @Test func `a row without isolation lists with no home variable added`() async throws {
    let runner = MockBackendProgram { _ in BackendFixtures.reply("model") }

    _ = try await BackendFixtures.service(programs: runner)
      .models(BackendFixtures.config(), backend: "c")

    let environment = try #require(await runner.specs.first).environment
    #expect(environment.keys.allSatisfy { !$0.hasPrefix("TEST_") })
  }
  // @use-case:end backends.catalogue.a-listing-runs-in-the-rows-own-isolated-homes#unit-tests.a-row-without-isolation-lists-as-before
}

// MARK: - Helpers

private extension AListingRunsInTheRowsOwnIsolatedHomesTests {
  static let opencodeHomes = [
    "XDG_CONFIG_HOME",
    "XDG_DATA_HOME",
    "XDG_CACHE_HOME",
    "XDG_STATE_HOME",
  ]
  static let base =
    #"{"provider":{"example":{"models":{"vendor/new-model":{"name":"new-model"}}}}}"#

  /// A printed-listing row isolating TEST_HOME, and TEST_DATA too.
  static func isolatedRow() -> CLI {
    var row = BackendFixtures.cli()
    row.isolation = Isolation(variable: "TEST_HOME", seed: "", also: ["TEST_DATA"])
    return row
  }

  /// One line per variable, saying what it names while the listing runs.
  static func describe(_ environment: [String: String], _ variables: [String]) -> String {
    variables.map { variable in
      guard let path = environment[variable] else { return variable + " unset" }
      guard let entries = try? FileManager.default.contentsOfDirectory(atPath: path)
      else { return variable + " missing" }
      // Another variable's own directory may sit inside this one.
      let foreign = entries.filter { name in
        !variables.contains { environment[$0] == path + "/" + name }
      }
      return variable + (foreign.isEmpty ? " empty" : " holds \(foreign)")
    }.joined(separator: "\n") + "\n"
  }

  /// The row the shipped template declares, loaded as a user's configuration would be.
  static func templateRow() throws -> CLI {
    let url = PackageRoot.url.appending(path: "templates/opencode.toml.template")
    let text = try String(contentsOf: url, encoding: .utf8)
    let document = try TOMLDocumentReader().read("schema = 1\n" + text)
    let outcome = CompatibleLoader().load(document)
    let configuration = try #require(outcome.configuration, "\(outcome)")
    return try #require(configuration.clis["opencode"] as? CLI)
  }
}
