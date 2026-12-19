import CoworkContract
import CoworkToolKit

/// What a task-run call did: the answer its plain call gives, the dispatch to
/// watch if it named one, and where that watch starts. A launch names its
/// backend and a resume its predecessor, for the task's status line.
struct Admitted {
  let answer: ToolResult
  let watched: DispatchID?
  var start = WatchStart()
  var backend: String?
  var predecessor: DispatchID?
}
