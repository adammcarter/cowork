import CoworkRecords
import CoworkToolKit

/// What a task-run call did: the answer its plain call gives, the dispatch to
/// watch if it named one, and where that watch starts.
struct Admitted {
  let answer: ToolResult
  let watched: DispatchID?
  var start = WatchStart()
}
