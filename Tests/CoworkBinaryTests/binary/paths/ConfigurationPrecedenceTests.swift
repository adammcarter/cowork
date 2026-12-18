import CoworkDaemon
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.paths.configuration-precedence")
struct ConfigurationPrecedenceTests {
  // @use-case:binary.paths.configuration-precedence#unit-tests.precedence
  @Test func precedence() throws {
    let paths = try BinaryPaths(
      config: "chosen.toml",
      records: nil,
      environment: [
        "COWORK_CONFIG": "/env/config",
        "COWORK_RECORDS": "/env/records",
      ],
      home: "/home",
      directory: "/work",
    )
    #expect(paths.configuration == "/work/chosen.toml")
    #expect(paths.records == "/env/records")
    let defaults = try BinaryPaths(
      config: nil,
      records: nil,
      environment: [:],
      home: "/home",
      directory: "/work",
    )
    #expect(defaults.configuration == "/home/.cowork/config.toml")
    #expect(defaults.records == "/home/.cowork/records")
    #expect(throws: (any Error).self) {
      try BinaryPaths(config: "", records: nil, environment: [:], home: "/home", directory: "/")
    }
  }
  // @use-case:end binary.paths.configuration-precedence#unit-tests.precedence
}
