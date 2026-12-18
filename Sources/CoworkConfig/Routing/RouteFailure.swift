/// A name no visible row answers to is unknown, and a masked row reads exactly as
/// one, so the refusal never says a hidden row exists. A visible row the session
/// may not run is unavailable; a visible row's model refusal names its limit.
public enum RouteFailure: Error, Equatable, Sendable {
  case unknown
  case unavailable
  case malformed
  case providerRequired
  case providerNotFronted
  case modelRequired
  case invalidSelection
  /// A limited CLI row requires an explicit model from its declared list.
  case modelNotAllowed(row: String, model: String?, allowed: [String])

  /// Stable machine-readable code, independent of a refusal's diagnostic detail.
  public var rawValue: String {
    switch self {
    case .unknown: "backend.unknown"
    case .unavailable: "backend.unavailable"
    case .malformed: "backend.malformed"
    case .providerRequired: "backend.provider_required"
    case .providerNotFronted: "backend.provider_not_fronted"
    case .modelRequired: "backend.model_required"
    case .invalidSelection: "project.invalid_selection"
    case .modelNotAllowed: "backend.model_not_allowed"
    }
  }

  /// The diagnostic carried through dispatch admission, with model choices escaped.
  public var message: String {
    guard case let .modelNotAllowed(row, model, allowed) = self else { return rawValue }
    let choice = model.map { "model \(String(reflecting: $0)) is not allowed" }
      ?? "an explicit model is required"
    return "\(rawValue): CLI \(String(reflecting: row)): \(choice); allowed_models = "
      + "[\(allowed.map { String(reflecting: $0) }.joined(separator: ", "))]"
  }
}
