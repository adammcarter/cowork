import CoworkTransport
import Foundation

/// Validate restrictions before Codable can ignore an unexpected key.
enum RegistryShape {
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
            Set(filter.keys).isSubset(of: [
              "id",
              "state",
              "backend",
              "session",
              "tag",
            ])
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
    case "sessionRoles": ["request"]
    case "startCorrelated": ["request", "launch", "row"]
    case "cancelCorrelated": ["request", "id"]
    case "output": ["request", "id", "stream", "offset", "limit"]
    case "backends", "backendModels", "backendProve": ["request", "backend"]
    default: throw CocoaError(.coderReadCorrupt)
    }
  }

  static func request(in line: String) -> String {
    guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
          object.count == 1, let fields = object.values.first as? [String: Any] else { return "" }
    return fields["request"] as? String ?? ""
  }
}
