import CoworkConfig
import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon

@Suite("backends.capabilities.a-row-states-evidence-and-never-a-verdict")
struct ARowStatesEvidenceAndNeverAVerdictTests {
  // @use-case:backends.capabilities.a-row-states-evidence-and-never-a-verdict#unit-tests.a-present-executable-buys-candidate-by-metadata-and-nothing-more
  @Test func `a present executable buys candidate_by_metadata and nothing more`() async throws {
    let rows = try await listing()
    let present = try #require(rows.first { $0.id == "present" })
    #expect(present.launchPreflight == "candidate_by_metadata")
    #expect(present.launchPreflightReason == "executable_found")
    #expect(present.configurationVerdict == "admitted")
  }

  // @use-case:end backends.capabilities.a-row-states-evidence-and-never-a-verdict#unit-tests.a-present-executable-buys-candidate-by-metadata-and-nothing-more

  // @use-case:backends.capabilities.a-row-states-evidence-and-never-a-verdict#unit-tests.a-pathname-that-names-nothing-reads-unavailable-with-the-reason
  @Test func `a pathname that names nothing reads unavailable, with the reason`() async throws {
    let rows = try await listing()
    let absent = try #require(rows.first { $0.id == "absent" })
    #expect(absent.launchPreflight == "unavailable")
    #expect(absent.launchPreflightReason == "executable_missing")
  }

  // @use-case:end backends.capabilities.a-row-states-evidence-and-never-a-verdict#unit-tests.a-pathname-that-names-nothing-reads-unavailable-with-the-reason

  // @use-case:backends.capabilities.a-row-states-evidence-and-never-a-verdict#unit-tests.an-endpoint-has-no-process-image-to-look-at
  @Test func `an endpoint has no process image to look at`() async throws {
    let rows = try await listing()
    let endpoint = try #require(rows.first { $0.id == "p" })
    #expect(endpoint.launchPreflight == "not_applicable")
    #expect(endpoint.launchPreflightReason == "no_process_image")
  }

  // @use-case:end backends.capabilities.a-row-states-evidence-and-never-a-verdict#unit-tests.an-endpoint-has-no-process-image-to-look-at

  // @use-case:backends.capabilities.a-row-states-evidence-and-never-a-verdict#unit-tests.no-aggregate-word-appears-anywhere-on-the-wire
  @Test(arguments: ["runnable", "available", "usable", "recommended", "context_dependent"])
  func `no aggregate word appears anywhere on the wire`(word: String) async throws {
    let encoded = try await encodedListing()
    let found = encoded.range(
      of: "\\b" + word + "\\b", options: [.regularExpression, .caseInsensitive],
    )
    #expect(found == nil, "the answer carries the aggregate word \(word)")
  }

  // @use-case:end backends.capabilities.a-row-states-evidence-and-never-a-verdict#unit-tests.no-aggregate-word-appears-anywhere-on-the-wire

  // @use-case:backends.capabilities.a-row-states-evidence-and-never-a-verdict#unit-tests.a-declared-session-reads-configured-unverified-however-good-the-look-was
  @Test func `a declared session reads configured_unverified, however good the look was`()
    async throws
  {
    let rows = try await listing()
    let session = try #require(rows.first { $0.id == "present" })
    #expect(session.session == "configured_unverified")
    #expect(session.interactive == "configured_unverified")
    // The filesystem evidence for this row is as good as it gets, and it still
    // buys nothing here: a look is not a handshake.
    #expect(session.launchPreflight == "candidate_by_metadata")
    let plain = try #require(rows.first { $0.id == "absent" })
    #expect(plain.session == "not_declared")
  }

  // @use-case:end backends.capabilities.a-row-states-evidence-and-never-a-verdict#unit-tests.a-declared-session-reads-configured-unverified-however-good-the-look-was

  // @use-case:backends.capabilities.a-row-states-evidence-and-never-a-verdict#unit-tests.each-row-names-the-snapshot-its-facts-came-from
  @Test func `each row names the snapshot its facts came from`() async throws {
    for row in try await listing() {
      #expect(row.snapshotRevision?.isEmpty == false, "\(row.id) named no snapshot")
    }
  }
  // @use-case:end backends.capabilities.a-row-states-evidence-and-never-a-verdict#unit-tests.each-row-names-the-snapshot-its-facts-came-from
}

private extension ARowStatesEvidenceAndNeverAVerdictTests {
  /// One snapshot of every shape a row can have: an executable that is there, one
  /// that is not, a declared session, and an endpoint with no process image.
  static func snapshot() -> any ConfigurationDescribing {
    var present = LaunchStage.minimalRow()
    present.executable = "/bin/sh"
    present.session = Session(protocolName: .streamJSON, args: [], driver: "retained-stdin")
    var absent = LaunchStage.minimalRow()
    absent.executable = "/not/a/real/executable"
    return Configuration(
      schemaVersion: 1,
      general: General(attachment: .detached),
      providers: ["p": BackendFixtures.endpoint(host: "one.invalid")],
      clis: ["present": present, "absent": absent],
    )
  }

  func listing() async throws -> [BackendDescription] {
    let rig = try await BackendListingRig.open(configuration: Self.snapshot())
    let rows = try await rig.list().rows
    await rig.close()
    return rows
  }

  /// The WHOLE answer as bytes, which is where an aggregate word would hide.
  func encodedListing() async throws -> String {
    let rig = try await BackendListingRig.open(configuration: Self.snapshot())
    let listing = try await rig.list()
    await rig.close()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try String(decoding: encoder.encode(listing), as: UTF8.self)
  }
}
