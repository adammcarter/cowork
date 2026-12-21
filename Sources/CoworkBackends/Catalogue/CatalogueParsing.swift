import CoreFoundation
import CoworkContract
import CoworkTransport
import Foundation

enum CatalogueParsing {
  static func structured(
    _ data: Data,
    backend: String,
    rpc: Bool,
    redaction: BackendRedaction,
  ) throws -> BackendCatalogue {
    guard JSONNesting.isWithinBound(data), !CatalogueKeys.repeated(data),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { throw BackendFailure.malformedBody }
    if rpc, object["error"] != nil {
      throw BackendFailure.noAnswer
    }
    guard let result = rpc ? object["result"] as? [String: Any] : object else {
      throw BackendFailure.malformedBody
    }
    try pagination(result, rpc: rpc)
    guard let members = result["data"] as? [[String: Any]]
    else { throw BackendFailure.malformedBody }
    var models: [CatalogueModel] = []
    var fallback: String?
    for member in members {
      let model = try model(member, rpc: rpc, redaction: redaction)
      models.append(model)
      if fallback == nil, member["isDefault"] as? Bool == true {
        fallback = model.id
      }
    }
    return BackendCatalogue(backend: backend, models: models, defaultModel: fallback)
  }

  private static func pagination(_ object: [String: Any], rpc: Bool) throws {
    if rpc {
      switch object["nextCursor"] {
      case nil, is NSNull: return
      case is String: throw BackendFailure.incompleteListing
      default: throw BackendFailure.malformedBody
      }
    }
    if let flag = object["has_more"] {
      guard let number = flag as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID()
      else { throw BackendFailure.malformedBody }
      if number.boolValue {
        throw BackendFailure.incompleteListing
      }
    }
  }

  private static func model(
    _ object: [String: Any],
    rpc: Bool,
    redaction: BackendRedaction,
  ) throws -> CatalogueModel {
    guard let id = object["id"] as? String, !id.isEmpty else { throw BackendFailure.malformedBody }
    guard rpc else { return CatalogueModel(id: redaction.text(id)) }
    var efforts: [String] = []
    if let declared = object["supportedReasoningEfforts"], !(declared is NSNull) {
      guard let entries = declared as? [[String: Any]] else { throw BackendFailure.malformedBody }
      for entry in entries {
        guard let effort = entry["reasoningEffort"] as? String, !effort.isEmpty
        else { throw BackendFailure.malformedBody }
        efforts.append(redaction.text(effort))
      }
    }
    let fallback = try defaultEffort(object)
    return CatalogueModel(
      id: redaction.text(id),
      efforts: efforts,
      defaultEffort: fallback.map(redaction.text),
    )
  }

  private static func defaultEffort(_ object: [String: Any]) throws -> String? {
    switch object["defaultReasoningEffort"] {
    case nil, is NSNull: nil
    case let value as String: value.isEmpty ? nil : value
    default: throw BackendFailure.malformedBody
    }
  }
}
