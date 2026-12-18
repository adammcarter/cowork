import CoworkToolKit

/// `clock` paces each launch's watch: production passes none and keeps the
/// real one.
public func writeTools(
  daemon: any DaemonCalling,
  session: String,
  clock: any Clock<Duration> = ContinuousClock(),
) -> [any ToolHandling] {
  let context = WriteContext(daemon: daemon, session: session, clock: clock)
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
  hangUp: (any HangUpNoticing)? = nil,
  clock: any Clock<Duration> = ContinuousClock(),
) -> [any ToolHandling] {
  let context = WriteContext(
    daemon: daemon,
    session: "worker",
    worker: environment["COWORK_DISPATCH_ID"],
    clock: clock,
    hangUp: hangUp,
  )
  return [
    TellHandler(context: context),
    AskHandler(context: context),
    ChildFinishHandler(context: context),
  ]
}
