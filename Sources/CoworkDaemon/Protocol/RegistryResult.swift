import CoworkBackends
import CoworkConfig
import CoworkFailures
import CoworkFiles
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
  case conversation(ConversationJournal)
  case conversationStatus(ConversationView)
  case followedUp(DispatchID)
  case status(Record)
  case waited(Waited)
  case listed(token: String, records: [Record], nextOffset: Int?, refusals: [SaidFailure])
  case tags([LedgerTag], refusals: [SaidFailure])
  case taskNote(TaskNote)
  /// A failure, said as its word and the id it is about: nothing it knows
  /// crosses.
  case failed(SaidFailure)
  /// The one refusal that carries data: a follow-up's backend moved since its
  /// predecessor ran, field by field, so the caller can acknowledge it.
  case backendChanged(BackendTransition, [BackendDifference])
  /// The daemon asked to retire if alone has begun retiring.
  case retired
}
