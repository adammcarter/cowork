import CoworkContract

package struct ReadArguments {
  package let values: [String: JSON]
  package init(_ arguments: JSON, schema: JSON) throws {
    guard let values = arguments.object
    else { throw ToolFailure(.argumentsNotObject, "Arguments must be an object") }
    let properties = schema["inputSchema"]["properties"].object ?? [:]
    if let stray = values.keys.sorted().first(where: { properties[$0] == nil }) {
      throw ToolFailure(.argumentUndeclared, "Undeclared argument: " + Excerpt.of(stray))
    }
    for name in schema["inputSchema"]["required"].array ?? [] {
      guard let key = name.string, values[key] != nil else {
        throw ToolFailure(.argumentMissing, "Missing required argument: " + (name.string ?? ""))
      }
    }
    self.values = values
  }

  package func string(_ key: String) throws -> String? {
    guard let value = values[key] else { return nil }
    guard let word = value.string else { throw ToolFailure(
      .argumentNotString,
      key + " must be a string",
    ) }
    return word
  }

  package func identifier() throws -> DispatchID {
    guard let word = try string("id"), let id = DispatchID(word) else {
      throw ToolFailure(owner: LedgerFailure.invalidID, "id must be a dispatch identifier")
    }
    return id
  }

  package func pageSize() throws -> Int {
    guard let value = values["max_rows"] else { return Int.max }
    guard let count = value.integer, count > 0, let size = Int(exactly: count) else {
      throw ToolFailure(
        owner: LedgerFailure.invalidLimit,
        "max_rows must be an integer of at least 1",
      )
    }
    return size
  }

  package func filter(session: String) throws -> LedgerFilter {
    let scope = try string("scope")
    guard scope == "session" || scope == "global" else {
      throw ToolFailure(.scopeRequired, "scope is required: exactly session or global")
    }
    let task = try string("task")
    if let task, task.isEmpty || task.utf8.count > 2048 {
      throw ToolFailure(.filterTaskSize, "task must contain 1 through 2048 UTF-8 bytes")
    }
    var workspace: LedgerWorkspace?
    // @use-case:tools.start.a-workspace-is-a-path-or-a-word#list-workspace-none
    // `none` is the word for a recorded absence; a JSON null still means it too.
    if values["workspace"] == .null || values["workspace"] == .string("none") {
      workspace = LedgerWorkspace.none
      // @use-case:end tools.start.a-workspace-is-a-path-or-a-word#list-workspace-none
    } else if let path = try string("workspace") {
      guard path.utf8.count <= 4096
      else { throw ToolFailure(.filterWorkspaceTooLong, "workspace exceeds 4096 UTF-8 bytes") }
      // `provisioned` selects how a DISPATCH gets its directory; no record ever
      // stores it as a path. Accepting it here would answer a plausible empty
      // page to a caller who carried the value across from start, and an empty
      // page is indistinguishable from a true absence.
      guard path != "provisioned" else {
        throw ToolFailure(
          .filterWorkspaceNotStored, "workspace filters recorded absolute workspace paths; "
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
        throw ToolFailure(.filterStateUnknown, "Unknown state: " + Excerpt.of(word))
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
    let detail = try string("detail")
    if let detail {
      // @use-case:tools.child.a-parent-reads-a-long-question-whole#detail-word
      guard ["status_only", "with_full_task", "with_full_question", "with_full_message"]
        .contains(detail)
      // @use-case:end tools.child.a-parent-reads-a-long-question-whole#detail-word
      else { throw ToolFailure(.detailUnknown, "Unknown detail: " + Excerpt.of(detail)) }
    }
    // @use-case:tools.child.a-parent-reads-anything-its-worker-said-whole#numbers-pair-with-their-detail
    let message = try counter("message")
    let question = try counter("question")
    if message != nil, detail != "with_full_message" {
      throw ToolFailure(.detailNumberStray, "message is read with detail with_full_message")
    }
    if question != nil, detail != "with_full_question" {
      throw ToolFailure(.detailNumberStray, "question is read with detail with_full_question")
    }
    if detail == "with_full_message", message == nil {
      throw ToolFailure(.detailNumberMissing, "with_full_message needs message, a message number")
    }
    // @use-case:end tools.child.a-parent-reads-anything-its-worker-said-whole#numbers-pair-with-their-detail
  }

  // @use-case:tools.child.a-parent-reads-anything-its-worker-said-whole#counter
  /// A positive exact integer, or nil when the argument is absent.
  package func counter(_ key: String) throws -> Int? {
    guard let value = values[key] else { return nil }
    guard let count = value.integer, count > 0, let number = Int(exactly: count) else {
      throw ToolFailure(.argumentNotCounter, key + " must be a positive exact counter")
    }
    return number
  }

  // @use-case:end tools.child.a-parent-reads-anything-its-worker-said-whole#counter

  package var fingerprint: JSON {
    .object(values.filter { $0.key != "cursor" && $0.key != "max_rows" })
  }
}
