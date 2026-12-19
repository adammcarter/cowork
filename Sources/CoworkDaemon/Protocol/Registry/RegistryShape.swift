import CoworkTransport
import Foundation

/// Validate restrictions before Codable can ignore an unexpected key.
enum RegistryShape {
  /// Every field `LedgerFilter` carries, and nothing else.
  ///
  /// This list stood apart from the struct and fell behind it: `task` and
  /// `workspace` were fields a caller could set, that `dispatch_list`
  /// advertised in its schema and `LedgerFilter.membership` matched on, and a
  /// request naming either was refused here before it was ever decoded — with
  /// a message about the line being unreadable, which is not what was wrong
  /// with it. Adding a field to the filter means adding it here, and the suite
  /// holds the two together so the next one cannot arrive quietly.
  static let filterFields: Set<String> = [
    "id",
    "state",
    "backend",
    "session",
    "tag",
    "task",
    "workspace",
  ]

  static func prepare(_ data: Data) throws -> Data {
    guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          object.count == 1,
          let verb = object.keys.first else { throw CocoaError(.coderReadCorrupt) }
    if verb == "start" || verb == "cancel" {
      return data
    }
    guard var fields = object[verb] as? [String: Any] else { throw CocoaError(.coderReadCorrupt) }
    let allowed = try allowedFields(verb)
    guard Set(fields.keys).isSubset(of: allowed) else { throw CocoaError(.coderReadCorrupt) }
    if verb == "list" || verb == "tags" {
      if fields["filter"] == nil ||
        fields["filter"] is NSNull
      {
        fields["filter"] = [String: Any]()
      }
      guard let filter = fields["filter"] as? [String: Any],
            Set(filter.keys).isSubset(of: Self.filterFields)
      else {
        throw CocoaError(.coderReadCorrupt)
      }
    }
    return try JSONSerialization.data(withJSONObject: [verb: fields])
  }

  private static func allowedFields(_ verb: String) throws -> Set<String> {
    switch verb {
    case "declare": ["request", "id", "report"]
    case "conversation": ["request", "id", "command"]
    case "conversationStatus": ["request", "id"]
    case "showed": ["request", "id", "count"]
    case "followUp": ["request", "predecessor", "launch"]
    case "status": [
        "request",
        "id",
      ]
    case "wait": [
        "request",
        "id",
        "milliseconds",
      ]
    case "list": [
        "request",
        "filter",
        "token",
        "offset",
        "limit",
      ]
    case "tags": [
        "request",
        "filter",
      ]
    default: try toolFields(verb)
    }
  }

  private static func toolFields(_ verb: String) throws -> Set<String> {
    switch verb {
    case "sessionRoles", "retireIfAlone", "configurationStanding": ["request"]
    case "startCorrelated": ["request", "launch", "row"]
    case "cancelCorrelated": ["request", "id"]
    case "output": ["request", "id", "stream", "offset", "limit", "from"]
    case "backends", "backendModels", "backendProve": ["request", "backend"]
    case "noteTask": ["request", "task", "dispatch", "watch", "start"]
    case "readTask": ["request", "task"]
    case "endTask": ["request", "task", "progress"]
    case "stopTask": ["request", "task"]
    default: throw CocoaError(.coderReadCorrupt)
    }
  }

  static func request(in line: String) -> String {
    guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
          object.count == 1, let fields = object.values.first as? [String: Any] else { return "" }
    return fields["request"] as? String ?? ""
  }
}
