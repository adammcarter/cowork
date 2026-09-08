import CoworkRecords
import CoworkRegistry

struct ReadArguments {
  let values: [String: JSON]
  init(_ arguments: JSON, schema: JSON) throws {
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

  func string(_ key: String) throws -> String? {
    guard let value = values[key] else { return nil }
    guard let word = value.string else { throw ToolFailure(message: key + " must be a string") }
    return word
  }

  func identifier() throws -> DispatchID {
    guard let word = try string("id"), let id = DispatchID(word) else {
      throw ToolFailure(message: "invalidID: id must be a dispatch identifier")
    }
    return id
  }

  func pageSize() throws -> Int {
    guard let value = values["max_rows"] else { return Int.max }
    guard let count = value.integer, count > 0, let size = Int(exactly: count) else {
      throw ToolFailure(message: "max_rows must be an integer of at least 1")
    }
    return size
  }

  func milliseconds() throws -> Int64 {
    guard let value = values["timeout_seconds"] else { return 60000 }
    guard let seconds = value.double, seconds.isFinite, seconds >= 0,
          seconds * 1000 <= Double(Int64.max / 2_000_000)
    else {
      throw ToolFailure(message: "timeout_seconds must be a finite nonnegative bounded number")
    }
    return Int64((seconds * 1000).rounded(.up))
  }

  func filter(session: String) throws -> LedgerFilter {
    let scope = try string("scope")
    guard scope == "session" || scope == "global" else {
      throw ToolFailure(message: "scope is required: exactly session or global")
    }
    if values["task"] != nil || values["workspace"] != nil {
      throw ToolFailure(
        message: "unsupportedFilter: task and workspace are not stored by this registry",
      )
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
    )
  }

  func statusDetail() throws {
    guard let detail = try string("detail") else { return }
    if detail == "with_full_task" {
      throw ToolFailure(message: "unsupportedDetail: exact task is not stored by this registry")
    }
    guard detail == "status_only"
    else { throw ToolFailure(message: "Unknown detail: " + Excerpt.of(detail)) }
  }

  var fingerprint: JSON {
    .object(values.filter { $0.key != "cursor" && $0.key != "max_rows" })
  }
}
