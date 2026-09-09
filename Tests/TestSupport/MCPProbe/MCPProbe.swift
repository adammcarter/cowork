import CoworkDaemon
import CoworkTools
import CoworkTransport

/// Stdio is real; registry facts are deterministic in this process probe.
@main
struct MCPProbe {
  static func main() async {
    let server = toolServer(
      input: DescriptorChannel(descriptor: 0),
      output: DescriptorChannel(descriptor: 1),
      daemon: ProbeDaemon(),
      hello: Introduction().hello(recordsPath: "/records", configurationPath: "/config"),
    )
    await server.run()
  }
}
