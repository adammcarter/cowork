import CoworkDaemon
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Foundation

/// Stdio is real; registry facts are deterministic in this process probe.
///
/// `COWORK_DISPATCH_ID` puts it on the WORKER surface, which is the one that
/// answers what it admitted after its harness hangs up.
@main
struct MCPProbe {
  static func main() async {
    let environment = ProcessInfo.processInfo.environment
    let worker = environment["COWORK_DISPATCH_ID"]
    let daemon = ProbeDaemon(journal: environment["COWORK_PROBE_JOURNAL"])
    let hangUp = worker == nil ? nil : HangUp()
    let server = toolServer(
      input: DescriptorChannel(descriptor: 0),
      output: DescriptorChannel(descriptor: 1),
      daemon: daemon,
      hello: Introduction().hello(recordsPath: "/records", configurationPath: "/config"),
      handlers: worker.map {
        childTools(daemon: daemon, environment: ["COWORK_DISPATCH_ID": $0], hangUp: hangUp)
      },
      hangUp: hangUp,
    )
    await server.run()
  }
}
