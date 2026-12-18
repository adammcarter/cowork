import CoworkConfig
import CoworkDaemon
import CoworkTransport
import Foundation
import Testing

@Suite("config.parity.legacy-translation")
struct LegacyTranslationTests {
  // @use-case:config.parity.legacy-translation#unit-tests.legacy-defaults
  @Test func `legacy defaults`() throws {
    let document = try TOMLDocumentReader().read("""
    [cli.worker]
    approval = "auto"
    executable = "/bin/cat"
    args = []
    task_delivery = "stdin_raw"
    [cli.worker.session]
    driver = "resume_per_turn"
    turn_seconds = 30
    """)
    guard case let .loaded(config) = CompatibleLoader().load(document) else {
      Issue.record("Legacy configuration refused")
      return
    }
    #expect(config.schemaVersion == 1)
    #expect(config.clis["worker"]?.output == .raw)
    #expect(config.clis["worker"]?.verdict == .exitCode)
    #expect(config.clis["worker"]?.session?.driver == "resume_per_turn")
    #expect(config.clis["worker"]?.session?.turnSeconds == 30)
  }

  // @use-case:end config.parity.legacy-translation#unit-tests.legacy-defaults

  // @use-case:config.parity.legacy-translation#unit-tests.unsupported-by-name
  @Test(arguments: [
    "idle_seconds",
    "output_field",
    "stop_reason_field",
    "declare_args",
    "prepend_exe_dir_to_path",
  ])
  func `unsupported by name`(_ key: String) throws {
    let doc = try TOMLDocumentReader().read("""
    [cli.worker]
    approval = "auto"
    executable = "/bin/cat"
    args = []
    task_delivery = "stdin_raw"
    \(key) = "unsupported"
    """)
    guard case let .refused(faults) = CompatibleLoader().load(doc) else {
      Issue.record("Unsupported key accepted")
      return
    }
    #expect(faults
      .contains { $0.path == "cli.worker.\(key)" && $0.message.contains("unsupported") })
  }

  // @use-case:end config.parity.legacy-translation#unit-tests.unsupported-by-name

  // @use-case:config.parity.legacy-translation#unit-tests.journal-driver-loads-with-legacy-arguments
  @Test(arguments: [
    false,
    true,
  ]) func `journal driver loads with legacy arguments`(_ explicit: Bool) throws {
    let doc = try TOMLDocumentReader().read("""
    \(explicit ? "schema = 1" : "")
    [cli.worker]
    approval = "auto"
    executable = "/bin/cat"
    args = ["--legacy-session"]
    task_delivery = "stdin_raw"
    output = "raw"
    verdict = "exit_code"
    [cli.worker.session]
    driver = "cowork-session-v1"
    """)
    let outcome = explicit ? V1Loader().load(doc) : CompatibleLoader().load(doc)
    guard case let .loaded(config) = outcome else {
      Issue.record("Implemented journal driver refused")
      return
    }
    #expect(config.clis["worker"]?.session?.args == ["--legacy-session"])
  }

  // @use-case:end config.parity.legacy-translation#unit-tests.journal-driver-loads-with-legacy-arguments

  // @use-case:config.parity.legacy-translation#unit-tests.explicit-session-arguments-win
  @Test(arguments: ["[]", "[\"--explicit\"]"])
  func `explicit session arguments win`(_ args: String) throws {
    let doc = try TOMLDocumentReader().read("""
    [cli.worker]
    approval = "auto"
    executable = "/bin/cat"
    args = ["--legacy-session"]
    task_delivery = "stdin_raw"
    [cli.worker.session]
    driver = "cowork-session-v1"
    args = \(args)
    """)
    guard case let .loaded(config) = CompatibleLoader().load(doc) else {
      Issue.record("Journal configuration refused")
      return
    }
    #expect(config.clis["worker"]?.session?.args == (args == "[]" ? [] : ["--explicit"]))
  }

  // @use-case:end config.parity.legacy-translation#unit-tests.explicit-session-arguments-win

  // @use-case:config.parity.legacy-translation#unit-tests.a-complete-configuration-loads
  @Test func `a complete configuration loads`() throws {
    let url = try #require(Bundle.module.url(
      forResource: "a-full-configuration",
      withExtension: "toml",
      subdirectory: "Fixtures",
    ))
    let doc = try TOMLDocumentReader().read(String(contentsOf: url, encoding: .utf8))
    guard case let .loaded(config) = CompatibleLoader().load(doc) else {
      Issue.record("Complete configuration refused")
      return
    }
    #expect(config.clis.count == 5)
    #expect(config.providers.count == 3)
  }

  // @use-case:end config.parity.legacy-translation#unit-tests.a-complete-configuration-loads

  // @use-case:config.parity.legacy-translation#unit-tests.explicit-version-is-strict
  @Test func `explicit version is strict`() {
    guard case .refused = CompatibleLoader().load(["schema": .integer(99)]) else {
      Issue.record("Unknown version accepted")
      return
    }
  }
  // @use-case:end config.parity.legacy-translation#unit-tests.explicit-version-is-strict
}
