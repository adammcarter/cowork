import CoworkBackends
import CoworkTransport
import CoworkWorkers
import Foundation

// swiftlint:disable discouraged_optional_boolean
/// ONE BACKEND, STATED IN LAYERS.
///
/// Every field here is one kind of evidence, kept apart from the others on
/// purpose. What the configuration admitted is not what a look at the filesystem
/// bought, and neither is what an endpoint said on the wire a moment ago. A
/// caller who is handed the layers can decide; a caller handed a word like
/// "available" has been decided for, by something that knew less than they do.
///
/// So there is no aggregate. `available`, `runnable`, `usable`, `recommended`
/// and `context_dependent` are absent from this type and from the wire, and the
/// absence is a rule rather than an oversight.
///
/// Never credentials, environment values, command arguments or a process image.
public struct BackendDescription: Codable, Sendable {
  public let id: String
  /// `id` escaped, bounded and framed for display. The raw `id` stays exactly as
  /// configured, because it is what a caller dispatches with.
  public let idDisplay: String
  public let kind: String
  public let model: String
  public let effort: Bool
  public let toolServers: Bool
  public let modelListing: Bool
  /// What the configuration reader decided about this row, in the reader's own
  /// vocabulary and never in a filesystem word.
  public let configurationVerdict: String
  /// The snapshot this row's facts came from — the same digest a dispatch to
  /// this row stores as its backend fingerprint.
  public let snapshotRevision: String?
  /// The ceiling a look can buy: `candidate_by_metadata`, `unavailable`, or
  /// `not_applicable` where there is no process image at all. Never a claim that
  /// a dispatch will run — a pathname is evidence about a name, never about
  /// bytes.
  public let launchPreflight: String
  public let launchPreflightReason: String?
  /// `configured_unverified` however good the filesystem evidence is: a look is
  /// not a handshake.
  public let interactive: String
  public let session: String
  /// Whether this row can carry standing instructions at all, said before
  /// anybody dispatches. Nil for a row with no standing mechanism to report.
  public let standing: Bool?
  public let standingReason: String?
  public let endpoint: String?
  public let reachability: String?
  public let reachabilityBasis: String?
  public let reachabilityHTTP: Int?
  public let reachabilityFault: String?
  public let reachabilityObservedAt: String?
  /// `env:NAME` for a credential that would not resolve. Never a value.
  public let credentialReference: String?
  public let declaredServers: [String]?
  /// Why the row's session would be refused: each a word, with the driver the
  /// row names beside it.
  public let warnings: [SessionWarning]?
  /// True where a configured value was too long to show whole, so nothing a
  /// caller reads was quietly cut.
  public let truncated: Bool

  /// The posture the row declared, or nil for an endpoint, which has no
  /// `[cli]` row and therefore no posture to report.
  public let approval: String?
  public init(
    id: String,
    kind: String,
    model: String,
    effort: Bool,
    toolServers: Bool,
    modelListing: Bool,
    configurationVerdict: String = "admitted",
    snapshotRevision: String? = nil,
    launchPreflight: String = "not_applicable",
    launchPreflightReason: String? = nil,
    interactive: String = "not_declared",
    session: String = "not_declared",
    standing: Bool? = nil,
    standingReason: String? = nil,
    endpoint: String? = nil,
    observation: EndpointObservation? = nil,
    declaredServers: [String]? = nil,
    warnings: [SessionWarning]? = nil,
    truncated: Bool = false,
    approval: String? = nil,
  ) {
    let rendered = BackendRendering.display(id)
    let shownEndpoint = (observation?.endpoint ?? endpoint).map(BackendRendering.display)
    self.approval = approval
    self.id = id
    idDisplay = rendered.value
    self.kind = kind
    self.model = model
    self.effort = effort
    self.toolServers = toolServers
    self.modelListing = modelListing
    self.configurationVerdict = configurationVerdict
    self.snapshotRevision = snapshotRevision
    self.launchPreflight = launchPreflight
    self.launchPreflightReason = launchPreflightReason
    self.interactive = interactive
    self.session = session
    self.standing = standing
    self.standingReason = standingReason
    self.endpoint = shownEndpoint?.value
    reachability = observation?.reachability.rawValue
    reachabilityBasis = observation?.basis
    reachabilityHTTP = observation?.status
    reachabilityFault = observation?.stop?.rawValue
    reachabilityObservedAt = observation?.observedAt.map(BackendDescription.stamp)
    credentialReference = observation?.credentialReference
    self.declaredServers = declaredServers
    self.warnings = warnings
    self.truncated = truncated || rendered.truncated || shownEndpoint?.truncated == true
  }

  /// UTC, to the second, in the one format a reader can parse without knowing
  /// where the daemon is.
  static func stamp(_ when: Date) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.string(from: when)
  }
}

// swiftlint:enable discouraged_optional_boolean
