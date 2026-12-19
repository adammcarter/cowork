/// Ephemeral launch material; the declaration token is never persisted in record metadata.
struct SessionJournalLaunch: Sendable {
  let reader: (any TurnJournalReading)?
  let environment: [String: String]
  let secrets: Set<String>
}
