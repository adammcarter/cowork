import CoworkBackends
import CoworkConfig
import CoworkContract
import CoworkDaemon
import CoworkTools
import CoworkTransport
import Foundation

/// A real daemon, over a real socket pair, answering real backend listings.
///
/// The listing is assembled by the daemon out of a snapshot, a look at the
/// filesystem and a probe, and every one of those seams is a different module.
/// Proving the row against the daemon rather than against one of the pieces is
/// what makes the answer the thing under test.
public struct BackendListingRig: Sendable {
  public let stage: DaemonStage
  public let rig: DaemonRig
  public let client: any DaemonCalling
  public let probe: MockEndpointProbe
  private let pair: SocketPair
  private let running: Task<Departure, Never>

  public static func open(
    configuration: any ConfigurationDescribing = MockScriptedConfiguration.oneRow(),
    probe: MockEndpointProbe = MockEndpointProbe(),
    credentials: [String: String] = [:],
    /// What the file says on each read after the first. Left alone it keeps
    /// saying the same thing, which is the ordinary case.
    afterwards: MockScriptedConfiguration.Says? = nil,
  ) async throws -> BackendListingRig {
    let stage = try DaemonStage(
      // The first read establishes the snapshot; `afterwards` is what the
      // session that attaches next finds.
      configuration: afterwards == nil ? [] : [.loads(configuration)],
      afterwards: afterwards ?? .loads(configuration),
    )
    let rig = DaemonRig(
      stage: stage,
      backends: BackendFixtures.service(
        probes: probe,
        credentials: EnvironmentCredentials(credentials),
      ),
    )
    let (running, _) = rig.start()
    let pair = SocketPair()
    let client = daemonClient(over: DescriptorChannel(descriptor: pair.theirs))
    await rig.acceptor.hand(SocketSession(
      over: DescriptorChannel(descriptor: pair.mine),
      clock: ManualClock(),
    ))
    _ = try await client.attach(stage.hello())
    return BackendListingRig(
      stage: stage, rig: rig, client: client, probe: probe, pair: pair, running: running,
    )
  }

  /// One listing, or a failure the caller can read. Never returns a half-answer.
  public func list(backend: String? = nil) async throws -> BackendsListing {
    let result = try await client.call(.backends(
      request: UUID().uuidString, backend: backend,
    ))
    guard case let .backends(listing) = result else {
      throw BackendListingFailure(result: "\(result)")
    }
    return listing
  }

  public func close() async {
    await client.close()
    pair.theyHangUp()
    await rig.stop(running)
  }
}
