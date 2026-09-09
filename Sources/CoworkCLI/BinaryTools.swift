import CoworkConfig
import CoworkToolKit
import CoworkTools

public func binaryTools(
  daemon: any DaemonCalling,
  session: String,
  worker: String?,
  roles: [RoleTemplate] = [],
) -> [any ToolHandling] {
  if let worker {
    return childTools(daemon: daemon, environment: ["COWORK_DISPATCH_ID": worker])
  }
  return readTools(daemon: daemon, session: session) + writeTools(daemon: daemon, session: session)
    + roleTools(roles, daemon: daemon, session: session)
}
