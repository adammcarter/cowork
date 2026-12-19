import Foundation

/// One dispatch, as stored.
public struct Record: RecordDescribing, Equatable, Codable {
  public let id: DispatchID
  public let backend: String
  public let intent: String
  /// Exact private brief; nil means unavailable on a historical record.
  public var task: String?
  public let origin: Origin
  public let startedAt: Date
  public var conversation: ConversationJournal?
  // Missing on fresh/historical records; records whether predecessor choices were proved.
  // swiftlint:disable:next discouraged_optional_boolean
  public var predecessorInheritanceProven: Bool?
  public var launchFacts: LaunchFacts?
  public var tags: [String]?
  /// Absolute execution bound frozen at launch; nil on older or unbounded records.
  public var launchDeadline: Date?
  public var pid: Int32?
  /// Written once when a launch is authorised; a second authorisation installs nothing.
  public var launchAuthorisedAt: Date?
  public var processStartTime: ProcessStartTime?
  public var continuation: String?
  public var declaredOutcome: DeclaredOutcome?
  public var verdictRule: String?
  /// What the row asked cowork to do with the bytes, frozen at admission, so a
  /// configuration changed afterwards never redescribes a settled dispatch.
  public var outputRule: String?
  public var ending: Ending?
  public var completion: Completion?
  public var launchFiles: [LaunchFile]?
  /// The settlement fault's word, or on a record written before words were
  /// stored, its text as it was stored.
  public var settlementFault: String?
  /// What the settlement fault said in any words, kept beside its word for the
  /// command line and never sent to a client.
  public var settlementFaultDetail: String?

  public init(
    id: DispatchID,
    backend: String,
    intent: String,
    origin: Origin,
    startedAt: Date,
    task: String? = nil,
    tags: [String]? = nil,
    pid: Int32? = nil,
    processStartTime: ProcessStartTime? = nil,
    continuation: String? = nil,
    ending: Ending? = nil,
    completion: Completion? = nil,
    launchFiles: [LaunchFile]? = nil,
    settlementFault: String? = nil,
  ) {
    self.id = id
    self.backend = backend
    self.intent = intent
    self.task = task
    self.origin = origin
    self.startedAt = startedAt
    self.tags = tags
    self.pid = pid
    self.processStartTime = processStartTime
    self.continuation = continuation
    self.ending = ending
    self.completion = completion
    self.launchFiles = launchFiles
    self.settlementFault = settlementFault
  }
}
