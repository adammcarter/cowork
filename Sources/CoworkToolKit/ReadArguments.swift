import CoworkRecords
import CoworkRegistry

package struct ReadArguments {
  package let values: [String: JSON]
  package init(_ arguments: JSON, schema: JSON) throws {
    guard let values = arguments.object
    else { throw ToolFailure(message: "Arguments must be an object") }
    let properties = schema["inputSchema"]["properties"].object ?? [:]
    if let stray = values.keys.sorted().first(where: { properties[$0] == nil }) {
      throw ToolFailure(message: "Undeclared argument: " + Excerpt.of(stray))
    }
    for name in schema["inputSchema"]["required"].array ?? [] {
      guard let key = name.string, values[key] != nil else {
        throw ToolFailure(message: "Missing required argument: " + (name.string ?? ""))
      }
    }
    self.values = values
  }

  package func string(_ key: String) throws -> String? {
    guard let value = values[key] else { return nil }
    guard let word = value.string else { throw ToolFailure(message: key + " must be a string") }
    return word
  }

  package func identifier() throws -> DispatchID {
    guard let word = try string("id"), let id = DispatchID(word) else {
      throw ToolFailure(message: "invalidID: id must be a dispatch identifier")
    }
    return id
  }

  package func pageSize() throws -> Int {
    guard let value = values["max_rows"] else { return Int.max }
    guard let count = value.integer, count > 0, let size = Int(exactly: count) else {
      throw ToolFailure(message: "max_rows must be an integer of at least 1")
    }
    return size
  }

  package func milliseconds() throws -> Int64 {
    guard let value = values["timeout_seconds"] else { return 60000 }
    guard let seconds = value.double, seconds.isFinite, seconds >= 0,
          seconds * 1000 <= Double(Int64.max / 2_000_000)
    else {
      throw ToolFailure(message: "timeout_seconds must be a finite nonnegative bounded number")
    }
    return Int64((seconds * 1000).rounded(.up))
  }

  package func filter(session: String) throws -> LedgerFilter {
    let scope = try string("scope")
    guard scope == "session" || scope == "global" else {
      throw ToolFailure(message: "scope is required: exactly session or global")
    }
    let task = try string("task")
    if let task, task.isEmpty || task.utf8.count > 2048 {
      throw ToolFailure(message: "task must contain 1 through 2048 UTF-8 bytes")
    }
    var workspace: LedgerWorkspace?
    if values["workspace"] == .null {
      workspace = LedgerWorkspace.none
    } else if let path = try string("workspace") {
      guard path.utf8.count <= 4096
      else { throw ToolFailure(message: "workspace exceeds 4096 UTF-8 bytes") }
      // `provisioned` selects how a DISPATCH gets its directory; no record ever
      // stores it as a path. Accepting it here would answer a plausible empty
      // page to a caller who carried the value across from start, and an empty
      // page is indistinguishable from a true absence.
      guard path != "provisioned" else {
        throw ToolFailure(
          message: "workspace filters recorded absolute workspace paths; "
            + "provisioned is a dispatch selection, not a stored path",
        )
      }
      workspace = .exact(path)
    }
    var id: DispatchID?
    if values["id"] != nil {
      id = try identifier()
    }
    var state: DispatchState?
    if let word = try string("state") {
      guard let parsed = DispatchState(rawValue: word) else {
        throw ToolFailure(message: "Unknown state: " + Excerpt.of(word))
      }
      state = parsed
    }
    return try LedgerFilter(
      id: id,
      state: state,
      backend: string("backend"),
      session: scope == "session" ? session : nil,
      tag: string("tag"),
      task: task,
      workspace: workspace,
    )
  }

  package func statusDetail() throws {
    guard let detail = try string("detail") else { return }
    guard detail == "status_only" || detail == "with_full_task"
    else { throw ToolFailure(message: "Unknown detail: " + Excerpt.of(detail)) }
  }

  package var fingerprint: JSON {
    .object(values.filter { $0.key != "cursor" && $0.key != "max_rows" })
  }
}
