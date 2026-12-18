import CoworkDaemon
import CoworkWorkers

extension SessionHello {
  /// This hello, stating that the workers this session launches are to be
  /// served through the official MCP SDK. Only `stdio --sdk` says so, so a
  /// daemon shared with ordinary sessions launches their workers as before.
  func launchingWorkersThroughSDK() -> SessionHello {
    SessionHello(
      processID: processID,
      workingDirectory: workingDirectory,
      environment: environment.merging(
        [ResolvedToolServer.builtInServerVariable: "sdk"],
      ) { _, stated in stated },
      recordsPath: recordsPath,
      configurationPath: configurationPath,
      build: build,
      executablePath: executablePath,
      lineage: lineage,
    )
  }
}
