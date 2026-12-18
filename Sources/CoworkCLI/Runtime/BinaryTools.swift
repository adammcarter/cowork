import CoworkConfig
import CoworkFailures
import CoworkToolKit
import CoworkTools

public func binaryTools(
  daemon: any DaemonCalling,
  session: String,
  worker: String?,
  roles: [RoleTemplate] = [],
  hangUp: (any HangUpNoticing)? = nil,
  failures: any FailureReporting = SessionFailureLines(),
) -> [any ToolHandling] {
  if let worker {
    return childTools(
      daemon: daemon,
      environment: ["COWORK_DISPATCH_ID": worker],
      hangUp: hangUp,
      failures: failures,
    )
  }
  return readTools(daemon: daemon, session: session, failures: failures)
    + writeTools(daemon: daemon, session: session, failures: failures)
    + roleTools(roles, daemon: daemon, session: session, failures: failures)
}
