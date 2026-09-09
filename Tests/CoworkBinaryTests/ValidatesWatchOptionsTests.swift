import CoworkDaemon

//: @use-case:binary.monitor.validates_watch_options
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.monitor.validates_watch_options")
struct ValidatesWatchOptionsTests {
  @Test func options() throws {
    let command = try MonitorCommand.parse([
      "id",
      "--records",
      "/r",
      "--for",
      "0s",
      "--emit",
      "jsonl",
    ])
    #expect(command.bound == 0)
    for words in [
      ["id", "--records", "/r", "--every", "0s"],
      ["id", "--records", "/r", "--include", "nope"],
      ["--records", "/r"],
    ] {
      #expect(throws: (any Error).self) { try MonitorCommand.parse(words) }
    }
  }

  @Test(arguments: ["--records", "--session", "--for", "--every", "--include", "--emit"])
  func `duplicate options are refused`(flag: String) {
    #expect(throws: (any Error).self) {
      try MonitorCommand.parse(["id", "--records", "/r", flag, "1s", flag, "2s"])
    }
  }
}

//: @use-case:end binary.monitor.validates_watch_options
