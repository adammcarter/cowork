/// One task's interest in one dispatch's events.
struct Watcher {
  let dispatch: String
  let status: @Sendable (String) async -> Void
}
