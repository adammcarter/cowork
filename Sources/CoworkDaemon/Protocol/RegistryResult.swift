import CoworkBackends
import CoworkConfig
import CoworkRecords
import CoworkRegistry
import CoworkTransport

public enum RegistryResult: Codable, Sendable {
  case sessionRoles(RoleSnapshot)
  case backendCatalogues([BackendCatalogue])
  case backendProof(CapabilityProof)
  case started(DispatchID)
  case output(OutputPage)
  case backends(BackendsListing)
  case unavailable(String)
  case conversation(ConversationJournal)
  case conversationStatus(ConversationView)
  case conversationRefused(ConversationFailure)
  case followedUp(DispatchID)
  case status(Record)
  case waited(Waited)
  case listed(token: String, records: [Record], nextOffset: Int?, refusals: [RecordStoreFailure])
  case tags([LedgerTag], refusals: [RecordStoreFailure])
  case refused(LedgerFailure)
  case invalidSnapshot
  case malformed(String)
  case answerTooLarge
  case taskNote(TaskNote)
  /// The daemon asked to retire if alone has begun retiring.
  case retired
}
