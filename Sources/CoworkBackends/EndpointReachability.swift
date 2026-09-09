/// Whether an endpoint answered, did not, or was never asked. Three states and
/// no fourth: "unknown" would be the aggregate this whole surface exists to
/// avoid.
public enum EndpointReachability: String, Codable, Sendable {
  case reachable
  case unreachable
  case notProbed = "not_probed"
}
