import CoworkConfig
import CoworkContract
import CoworkTransport
import CoworkWorkers

struct SessionStamp {
  let hello: SessionHello

  /// What the session SAID, over anything the request states for itself. A
  /// session cannot file work under another session's name, and the daemon's
  /// own process never appears on a record.
  func request(_ request: LaunchRequest) -> LaunchRequest {
    request.updating {
      $0.origin = hello.origin
      $0.invocation = request.provisionWorkspace == true ? request
        .invocation : placed(request.invocation)
    }
  }

  /// A worker whose ask names no workspace runs where the SESSION is, never
  /// where the daemon is: the daemon left the directory it was started in, and
  /// a worker inheriting that would run at the root of the disk.
  private func placed(
    _ invocation: InvocationRequest,
  ) -> InvocationRequest {
    guard invocation.workspace == nil else { return invocation }
    return invocation.updating { $0.fallbackWorkingDirectory = hello.workingDirectory }
  }
}
