import CoworkFailures
import CoworkToolKit
import Foundation

/// `failures` is where a failed call's detail is written: the session's
/// stderr unless a test keeps it.
public func readTools(
  daemon: any DaemonCalling,
  session: String,
  failures: any FailureReporting = SessionFailureLines(),
) -> [any ToolHandling] {
  let context = ReadContext(daemon: daemon, session: session, failures: failures)
  return [
    StatusHandler(context: context),
    ListHandler(context: context),
    TagsHandler(context: context),
  ]
}
