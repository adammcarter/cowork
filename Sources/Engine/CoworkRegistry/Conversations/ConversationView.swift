import CoworkRecords

public struct ConversationView: Codable, Equatable, Sendable {
  public let journal: ConversationJournal
  public let unreadMessages: Int
  public let driverAvailable: Bool
  public let transferFailed: Bool

  public init(
    journal: ConversationJournal,
    unreadMessages: Int,
    driverAvailable: Bool,
    transferFailed: Bool,
  ) {
    self.journal = journal
    self.unreadMessages = unreadMessages
    self.driverAvailable = driverAvailable
    self.transferFailed = transferFailed
  }
}
