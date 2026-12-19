import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkTools
import CoworkTransport

/// Tool handlers use the production daemon client over a real socket pair.
public struct WriteToolsRig: Sendable {
  public let stage: DaemonStage
  public let rig: DaemonRig
  public let client: any DaemonCalling
  private let pair: SocketPair
  private let running: Task<Departure, Never>

  public init(
    stage: DaemonStage,
    rig: DaemonRig,
    client: any DaemonCalling,
    pair: SocketPair,
    running: Task<Departure, Never>,
  ) {
    self.stage = stage
    self.rig = rig
    self.client = client
    self.pair = pair
    self.running = running
  }

  public static func open(ceilings: OutputCeilings = .none) async throws -> WriteToolsRig {
    try await open(stage: DaemonStage(ceilings: ceilings))
  }

  /// The same rig over a stage a test built itself, for a suite that needs the
  /// daemon to be reading a particular configuration.
  public static func open(stage: DaemonStage) async throws -> WriteToolsRig {
    let rig = DaemonRig(stage: stage)
    let (running, _) = rig.start()
    let pair = SocketPair()
    let client = daemonClient(over: DescriptorChannel(descriptor: pair.theirs))
    await rig.acceptor.hand(SocketSession(
      over: DescriptorChannel(descriptor: pair.mine),
      clock: ManualClock(),
    ))
    _ = try await client.attach(stage.hello())
    return WriteToolsRig(stage: stage, rig: rig, client: client, pair: pair, running: running)
  }

  public func close() async {
    await client.close()
    pair.theyHangUp()
    await rig.stop(running)
  }
}
