/// Closed refusals do not disclose masked backend names or configuration values.
public enum RouteFailure: String, Error, Sendable {
  case unavailable = "backend.unavailable"
  case malformed = "backend.malformed"
  case providerRequired = "backend.provider_required"
  case providerNotFronted = "backend.provider_not_fronted"
  case modelRequired = "backend.model_required"
  case invalidSelection = "project.invalid_selection"
}
