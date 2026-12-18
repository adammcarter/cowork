import CoworkDaemon
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Foundation

/// Stdio is real; registry facts are deterministic in this process probe.
///
/// `COWORK_DISPATCH_ID` puts it on the WORKER surface, which is the one that
/// answers what it admitted after its harness hangs up. `COWORK_PROBE_SDK`
/// serves the same surface through the official MCP SDK.
@main
struct MCPProbe {
  static func main() async {
    let environment = ProcessInfo.processInfo.environment
    let worker = environment["COWORK_DISPATCH_ID"]
    let daemon = ProbeDaemon(journal: environment["COWORK_PROBE_JOURNAL"])
    let hangUp = worker == nil ? nil : HangUp()
    let hello = Introduction().hello(recordsPath: "/records", configurationPath: "/config")
    let handlers = worker.map {
      childTools(daemon: daemon, environment: ["COWORK_DISPATCH_ID": $0], hangUp: hangUp)
    }
    let server = environment["COWORK_PROBE_SDK"] == nil
      ? toolServer(
        input: DescriptorChannel(descriptor: 0),
        output: DescriptorChannel(descriptor: 1),
        daemon: daemon,
        hello: hello,
        handlers: handlers,
        hangUp: hangUp,
      )
      : sdkToolServer(
        input: DescriptorChannel(descriptor: 0),
        output: DescriptorChannel(descriptor: 1),
        daemon: daemon,
        hello: hello,
        handlers: handlers,
        hangUp: hangUp,
      )
    await server.run()
  }
}
