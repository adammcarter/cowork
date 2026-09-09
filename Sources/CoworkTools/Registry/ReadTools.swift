import CoworkToolKit
import Foundation

public func readTools(daemon: any DaemonCalling, session: String) -> [any ToolHandling] {
  let context = ReadContext(daemon: daemon, session: session)
  return [
    StatusHandler(context: context),
    WaitHandler(context: context),
    ListHandler(context: context),
    TagsHandler(context: context),
  ]
}
