import CoworkConfig
import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon

@Suite("backends.snapshot.a-revision-identifies-the-configuration-it-answered-from")
struct ARevisionIdentifiesTheConfigurationItAnsweredFromTests {
  // @use-case:backends.snapshot.a-revision-identifies-the-configuration-it-answered-from#unit-tests.the-listing-serves-the-same-digest-a-dispatch-to-that-row-would-store
  @Test func `the listing serves the same digest a dispatch to that row would store`()
    async throws
  {
    let configuration = Self.snapshot()
    let rig = try await BackendListingRig.open(configuration: configuration)
    let row = try #require(try await rig.list().rows.first { $0.id == "c" })
    await rig.close()
    // The one derivation: what a launch freezes onto a record as its backend
    // fingerprint is what a listing quotes, so a caller compares rather than
    // translates.
    #expect(try row.snapshotRevision == (backendFingerprinter().fingerprint(
      "c", in: configuration,
    )))
  }

  // @use-case:end backends.snapshot.a-revision-identifies-the-configuration-it-answered-from#unit-tests.the-listing-serves-the-same-digest-a-dispatch-to-that-row-would-store

  // @use-case:backends.snapshot.a-revision-identifies-the-configuration-it-answered-from#unit-tests.a-field-that-changes-what-a-row-would-send-changes-the-revision
  @Test(arguments: [0, 1, 2, 3])
  func `a field that changes what a row would send changes the revision`(field: Int) throws {
    var moved = Self.cli()
    switch field {
    case 0: moved.executable = "/bin/other"
    case 1: moved.args = ["--different", "{task}"]
    case 2: moved.modelArgs = ["--m", "{model}"]
    default: moved.timeoutSeconds = 99
    }
    #expect(try revision(of: moved) != revision(of: Self.cli()))
  }

  // @use-case:end backends.snapshot.a-revision-identifies-the-configuration-it-answered-from#unit-tests.a-field-that-changes-what-a-row-would-send-changes-the-revision

  // @use-case:backends.snapshot.a-revision-identifies-the-configuration-it-answered-from#unit-tests.an-omitted-path-and-the-identical-default-spelled-out-are-two-snapshots
  @Test func `an omitted path and the identical default spelled out are two snapshots`() throws {
    let omitted = BackendFixtures.endpoints(["p": BackendFixtures.endpoint(
      host: "one.invalid", path: nil,
    )])
    let spelled = BackendFixtures.endpoints(["p": BackendFixtures.endpoint(
      host: "one.invalid", path: "",
    )])
    #expect(try providerFingerprinter().fingerprint("p", in: omitted)
      != providerFingerprinter().fingerprint("p", in: spelled))
  }

  // @use-case:end backends.snapshot.a-revision-identifies-the-configuration-it-answered-from#unit-tests.an-omitted-path-and-the-identical-default-spelled-out-are-two-snapshots

  // @use-case:backends.snapshot.a-revision-identifies-the-configuration-it-answered-from#unit-tests.the-resolved-credential-value-never-moves-the-revision-only-the-reference
  @Test func `the resolved credential value never moves the revision, only the reference`()
    throws
  {
    let keyed = BackendFixtures.endpoints(["p": BackendFixtures.endpoint(
      host: "one.invalid", credential: CredentialReference(variable: "KEY"),
    )])
    let renamed = BackendFixtures.endpoints(["p": BackendFixtures.endpoint(
      host: "one.invalid", credential: CredentialReference(variable: "OTHER"),
    )])
    let unset = BackendFixtures.endpoints(["p": BackendFixtures.endpoint(host: "one.invalid")])
    let digest = try providerFingerprinter().fingerprint("p", in: keyed)
    // Setting, rotating or unsetting the VALUE cannot be observed here at all —
    // no value is read. Renaming the reference is a configuration change and is.
    #expect(try digest == providerFingerprinter().fingerprint("p", in: keyed))
    #expect(try digest != providerFingerprinter().fingerprint("p", in: renamed))
    #expect(try digest != providerFingerprinter().fingerprint("p", in: unset))
  }

  // @use-case:end backends.snapshot.a-revision-identifies-the-configuration-it-answered-from#unit-tests.the-resolved-credential-value-never-moves-the-revision-only-the-reference

  // @use-case:backends.snapshot.a-revision-identifies-the-configuration-it-answered-from#unit-tests.an-endpoint-row-earns-a-revision-of-its-own
  @Test func `an endpoint row earns a revision of its own`() async throws {
    let rig = try await BackendListingRig.open(configuration: Self.snapshot())
    let rows = try await rig.list().rows
    await rig.close()
    let endpoint = try #require(rows.first { $0.id == "p" })
    let cli = try #require(rows.first { $0.id == "c" })
    #expect(endpoint.snapshotRevision?.isEmpty == false)
    #expect(endpoint.snapshotRevision != cli.snapshotRevision)
  }
  // @use-case:end backends.snapshot.a-revision-identifies-the-configuration-it-answered-from#unit-tests.an-endpoint-row-earns-a-revision-of-its-own
}

private extension ARevisionIdentifiesTheConfigurationItAnsweredFromTests {
  static func cli() -> CLI {
    var row = LaunchStage.minimalRow()
    row.executable = "/bin/sh"
    return row
  }

  static func snapshot() -> any ConfigurationDescribing {
    Configuration(
      schemaVersion: 1,
      general: General(attachment: .detached),
      providers: ["p": BackendFixtures.endpoint(host: "one.invalid")],
      clis: ["c": cli()],
    )
  }

  func revision(of row: CLI) throws -> String {
    try backendFingerprinter().fingerprint("c", in: Configuration(
      schemaVersion: 1,
      general: General(attachment: .detached),
      clis: ["c": row],
    ))
  }
}
