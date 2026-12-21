import CoworkRecords
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.process.a-nul-byte-is-refused-by-its-own-name")
struct ANulByteIsRefusedByItsOwnNameTests {
  // @use-case:workers.process.a-nul-byte-is-refused-by-its-own-name#unit-tests.no-part-of-a-spec-may-hold-one
  @Test(arguments: [
    Self.spec(executable: "/bin/sh\0x"),
    Self.spec(arguments: ["-c", "a\0b"]),
    Self.spec(environment: ["NAME\0": "value"]),
    Self.spec(environment: ["NAME": "\0"]),
    Self.spec(workingDirectory: "/tmp\0"),
  ])
  func `no part of a spec may hold one`(spec: ProcessSpec) async {
    let starter = MockSpawner()
    await #expect(throws: SpawnFailure.nulByte) {
      try await ProcessSpawner(starting: starter).spawn(spec)
    }
    #expect(await starter.specs.isEmpty)
  }
  // @use-case:end workers.process.a-nul-byte-is-refused-by-its-own-name#unit-tests.no-part-of-a-spec-may-hold-one
}

private extension ANulByteIsRefusedByItsOwnNameTests {
  static func spec(
    executable: String = "/bin/sh",
    arguments: [String] = [],
    environment: [String: String] = [:],
    workingDirectory: String? = nil,
  ) -> ProcessSpec {
    ProcessSpec(
      executable: executable,
      arguments: arguments,
      environment: environment,
      workingDirectory: workingDirectory,
    )
  }
}
