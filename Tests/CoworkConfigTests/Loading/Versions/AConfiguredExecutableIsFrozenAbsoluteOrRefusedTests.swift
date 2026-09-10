//: @use-case:config.loading.a_configured_executable_is_frozen_absolute_or_refused
import Foundation
import Testing
import TestSupport
@testable import CoworkConfig

/// The program a row names is decided once, at load, and frozen absolute.
@Suite("config.loading.a_configured_executable_is_frozen_absolute_or_refused")
struct AConfiguredExecutableIsFrozenAbsoluteOrRefusedTests {
  let loader: any ConfigurationLoading = V1Loader()

  @Test func `an absolute pathname is frozen into the snapshot unchanged`() throws {
    let configuration = try #require(loader.load(Self.document("/opt/bin/c")).configuration)
    #expect(configuration.clis["c"]?.executable == "/opt/bin/c")
  }

  @Test func `a tilde form is expanded before it is admitted`() throws {
    let configuration = try #require(loader.load(Self.document("~/.local/bin/c")).configuration)
    let executable = try #require(configuration.clis["c"]?.executable)
    #expect(executable == NSHomeDirectory() + "/.local/bin/c")
    #expect(executable.hasPrefix("/"))
    #expect(!executable.contains("~"))
  }

  @Test(arguments: ["c", "claude", "./c", "../bin/c", "bin/c", "", "   ", "$HOME/c", "~other/c"])
  func `anything that is not an absolute pathname is refused by row name`(
    spelling: String,
  ) throws {
    let outcome = loader.load(Self.document(spelling))
    #expect(outcome.configuration == nil)
    let refusal = try #require(
      outcome.refusals.first { $0.path == "cli.c.executable" },
      "\(outcome.refusals)",
    )
    #expect(refusal == .notAnAbsolutePath(at: "cli.c.executable", found: spelling))
    #expect(!refusal.message.isEmpty)
  }

  @Test func `the refusal names the row it is about, out of several`() throws {
    var document = Self.document("/opt/bin/c")
    var clis = try #require(document["cli"]?.table)
    clis["bad"] = .table([
      "executable": .string("claude"),
      "args": .array([.string("{task}")]),
      "task_delivery": .string("argv"),
      "output": .string("raw"),
      "verdict": .string("exit_code"),
      "approval": .string("auto"),
    ])
    document["cli"] = .table(clis)
    let outcome = loader.load(document)
    #expect(outcome.refusals.map(\.path) == ["cli.bad.executable"])
  }

  @Test func `a tilde inside a path is not a home and is refused`() {
    #expect(loader.load(Self.document("/opt/~/c")).configuration?.clis["c"]?
      .executable == "/opt/~/c")
    let outcome = loader.load(Self.document("~"))
    #expect(outcome.configuration?.clis["c"]?.executable == NSHomeDirectory())
  }

  @Test func `no accepted backend holds a non-absolute executable`() throws {
    let configuration = try #require(loader.load(Self.document("~/.local/bin/c")).configuration)
    #expect(configuration.clis.values.allSatisfy { $0.executable.hasPrefix("/") })
  }
}

private extension AConfiguredExecutableIsFrozenAbsoluteOrRefusedTests {
  static func document(_ executable: String) -> [String: ConfigValue] {
    [
      "schema": .integer(1),
      "cli": .table([
        "c": .table([
          "executable": .string(executable),
          "args": .array([.string("{task}")]),
          "task_delivery": .string("argv"),
          "output": .string("raw"),
          "verdict": .string("exit_code"),
          "approval": .string("auto"),
        ]),
      ]),
    ]
  }
}

//: @use-case:end config.loading.a_configured_executable_is_frozen_absolute_or_refused
