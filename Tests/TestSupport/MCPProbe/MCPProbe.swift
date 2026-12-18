import CoworkConfig
import CoworkDaemon
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Foundation

/// Stdio is real; registry facts are deterministic in this process probe.
///
/// `COWORK_DISPATCH_ID` puts it on the WORKER surface, which is the one that
/// answers what it admitted after its harness hangs up. `COWORK_PROBE_SDK`
/// serves the same surface through the official MCP SDK. `COWORK_PROBE_ROLES`
/// names a role directory and turns on a parent session whose daemon answers
/// what its diagnostics read, with one tool that runs as a task; it reads the
/// directory itself as it starts, as `stdio` does.
@main
struct MCPProbe {
  static func main() async {
    let environment = ProcessInfo.processInfo.environment
    let worker = environment["COWORK_DISPATCH_ID"]
    let roles = environment["COWORK_PROBE_ROLES"]
    let daemon = ProbeDaemon(journal: environment["COWORK_PROBE_JOURNAL"], roles: roles)
    let hangUp = worker == nil ? nil : HangUp()
    let hello = Introduction().hello(recordsPath: "/records", configurationPath: "/config")
    let handlers: [any ToolHandling]? = roles == nil
      ? worker.map {
        childTools(daemon: daemon, environment: ["COWORK_DISPATCH_ID": $0], hangUp: hangUp)
      }
      : [ProbeWatchTool(daemon: daemon)]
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
        refusedRoles: roles.map { RoleFiles().read(directory: $0, project: true).warnings },
      )
    await server.run()
  }
}
