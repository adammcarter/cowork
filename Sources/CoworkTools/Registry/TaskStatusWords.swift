import CoworkContract
import CoworkToolKit

// @use-case:tools.sdk-session.a-working-task-names-its-step-and-dispatch#words
/// The readable line a working task carries: the step it watches and the
/// dispatch it serves, short enough for one /tasks row. It names no task text,
/// no intent and no credential.
struct TaskStatusWords {
  /// The longest a backend is shown, before its `…`.
  static let backendWidth = 14

  let kind: TaskWatch
  let dispatch: DispatchID
  var backend: String?
  var predecessor: DispatchID?

  var line: String {
    switch kind {
    case .launch:
      (["launch"] + (backend.map { [Self.shown($0)] } ?? []) + [Self.short(dispatch)])
        .joined(separator: " · ")
    case .reply:
      "reply to " + Self.short(dispatch)
    case .resume:
      "resume of " + (predecessor.map { Self.short($0) + " → " } ?? "") + Self.short(dispatch)
    case .wait:
      "watching " + Self.short(dispatch)
    }
  }

  /// A dispatch as `d_…` and the last four characters of its id: the end that
  /// differs between dispatches minted together.
  static func short(_ dispatch: DispatchID) -> String {
    DispatchID.prefix + "…" + dispatch.value.suffix(4)
  }

  /// The backend through the one escape grammar, cut in whole escaped
  /// characters to `backendWidth` and `…`, so it can neither break the line
  /// nor leave half an escape behind.
  static func shown(_ backend: String) -> String {
    var shown = ""
    for character in backend {
      let token = Excerpt.of(String(character))
      guard shown.count + token.count <= backendWidth else { return shown + "…" }
      shown += token
    }
    return shown
  }
}

// @use-case:end tools.sdk-session.a-working-task-names-its-step-and-dispatch#words
