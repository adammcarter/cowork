import CoworkToolKit

public func writeTools(daemon: any DaemonCalling, session: String) -> [any ToolHandling] {
  let context = WriteContext(daemon: daemon, session: session)
  return [
    StartHandler(context: context),
    ResumeHandler(context: context),
    ReplyHandler(context: context),
    FinishHandler(context: context),
    CancelHandler(context: context),
    OutputHandler(context: context),
    BackendsHandler(context: context),
    ModelsHandler(context: context),
    ProveHandler(context: context),
  ]
}

/// The binary supplies the worker environment, never a tool argument or daemon process environment.
public func childTools(
  daemon: any DaemonCalling,
  environment: [String: String],
) -> [any ToolHandling] {
  let context = WriteContext(
    daemon: daemon,
    session: "worker",
    worker: environment["COWORK_DISPATCH_ID"],
  )
  return [
    TellHandler(context: context),
    AskHandler(context: context),
    ChildFinishHandler(context: context),
  ]
}
