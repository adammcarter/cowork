import CoworkBackends
import CoworkConfig
import Foundation
import Testing
import TestSupport

@Suite("backends.proof.a-failed-probe-is-never-a-permanent-verdict")
struct AFailedProbeIsNeverAPermanentVerdictTests {
  // @use-case:backends.proof.a-failed-probe-is-never-a-permanent-verdict#unit-tests.a-second-call-re-runs-rather-than-serving-the-first-call-s-failure
  @Test func `a second call re-runs rather than serving the first call's failure`() async throws {
    let files = MockProofFiles()
    let working = Working()
    let runner = MockBackendProgram { spec in
      guard await working.isWorking else { return BackendFixtures.reply("", ending: "exit:1") }
      await files.write(task: spec.arguments.last ?? "")
      return BackendFixtures.reply("")
    }
    let backend = BackendFixtures.service(programs: runner, files: files)
    let first = try await backend.prove(BackendFixtures.config(), backend: "c")
    #expect(first.hands == "not_proven")
    #expect(first.basis == "dispatch")
    let after = await runner.specs.count

    await working.fix()
    let second = try await backend.prove(BackendFixtures.config(), backend: "c")
    #expect(second.hands == "proven")
    #expect(second.basis == "written_file")
    // The second call RAN the backend rather than replaying the first's attempts.
    #expect(await runner.specs.count > after)
  }

  // @use-case:end backends.proof.a-failed-probe-is-never-a-permanent-verdict#unit-tests.a-second-call-re-runs-rather-than-serving-the-first-call-s-failure

  // @use-case:backends.proof.a-failed-probe-is-never-a-permanent-verdict#unit-tests.two-failing-calls-each-stand-on-their-own-attempts
  @Test func `two failing calls each stand on their own attempts`() async throws {
    let runner = MockBackendProgram { _ in BackendFixtures.reply("", ending: "exit:1") }
    let backend = BackendFixtures.service(programs: runner, files: MockProofFiles())
    let first = try await backend.prove(BackendFixtures.config(), backend: "c")
    let second = try await backend.prove(BackendFixtures.config(), backend: "c")
    #expect(first.hands == "not_proven")
    #expect(second.hands == "not_proven")
    #expect(await runner.specs.count == first.attempts.count + second.attempts.count)
  }
  // @use-case:end backends.proof.a-failed-probe-is-never-a-permanent-verdict#unit-tests.two-failing-calls-each-stand-on-their-own-attempts
}

private extension AFailedProbeIsNeverAPermanentVerdictTests {
  /// Whatever was wrong the first time, fixed between the two calls.
  actor Working {
    private(set) var isWorking = false
    func fix() {
      isWorking = true
    }
  }
}
