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
    let stage = try DaemonStage(ceilings: ceilings)
    let rig = DaemonRig(stage: stage)
    let (running, _) = rig.start()
    let pair = SocketPair()
    let client = daemonClient(over: DescriptorChannel(descriptor: pair.theirs))
    await rig.acceptor.hand(SocketSession(over: DescriptorChannel(descriptor: pair.mine)))
    _ = try await client.attach(stage.hello())
    return WriteToolsRig(stage: stage, rig: rig, client: client, pair: pair, running: running)
  }

  public func close() async {
    await client.close()
    pair.theyHangUp()
    await rig.stop(running)
  }
}
