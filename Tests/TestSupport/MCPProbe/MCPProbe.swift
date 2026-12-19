import CoworkConfig
import CoworkDaemon
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Foundation

/// Stdio is real; registry facts are deterministic in this process probe.
///
/// `COWORK_DISPATCH_ID` puts it on the WORKER surface, which is the one that
/// answers what it admitted after its harness hangs up. `COWORK_PROBE_DIAGNOSTICS`
/// turns on a parent session whose daemon answers what its diagnostics read,
/// with one tool that runs as a task.
@main
struct MCPProbe {
  static func main() async {
    let environment = ProcessInfo.processInfo.environment
    let worker = environment["COWORK_DISPATCH_ID"]
    let diagnostics = environment["COWORK_PROBE_DIAGNOSTICS"]
    let daemon = ProbeDaemon(
      journal: environment["COWORK_PROBE_JOURNAL"],
      diagnostics: diagnostics,
    )
    let hangUp = worker == nil ? nil : HangUp()
    let hello = Introduction().hello(recordsPath: "/records", configurationPath: "/config")
    let handlers: [any ToolHandling]? = diagnostics == nil
      ? worker.map {
        childTools(daemon: daemon, environment: ["COWORK_DISPATCH_ID": $0], hangUp: hangUp)
      }
      : [ProbeWatchTool(daemon: daemon)]
    let server = sdkToolServer(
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
