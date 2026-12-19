import CoworkFailures
import CoworkRecords
import CoworkRegistry
import CoworkTransport
import Foundation

// @use-case:registry.cross-process.a-failure-crosses-as-a-word-and-an-id#registry-reader
/// The registry's reads for one connection. A read that fails is said as its
/// word and id; what it knows is written to the daemon's stderr.
actor RegistryReader: RegistryAnswering, FailureSaying {
  private let ledger: any LedgerReading
  private let waits: any Waiting
  let failures: any FailureReporting
  private var snapshot: LedgerSnapshot?
  private var token: String?
  private var capturedFilter: [UInt8] = []
  private var closed = false

  func close() {
    closed = true
    snapshot = nil
    token = nil
    capturedFilter = []
  }

  init(
    ledger: any LedgerReading,
    waits: any Waiting,
    failures: any FailureReporting,
  ) {
    self.ledger = ledger
    self.waits = waits
    self.failures = failures
  }

  func answer(_ ask: SessionAsk) async -> SessionAnswer? {
    guard !closed, !Task.isCancelled else { return nil }
    guard RegistryInput.valid(ask) else {
      return await SessionAnswer(
        request: ClientExcerpt.of(RegistryInput.request(ask) ?? ""),
        result: say(DaemonRefusal.requestMalformed("invalid registry request")),
      )
    }
    switch ask {
    case let .status(request, id):
      let result: RegistryResult
      do {
        result = try await .status(ledger.status(id))
      } catch {
        result = await say(error, about: DispatchID(id))
      }
      return SessionAnswer(request: request, result: result)
    case let .list(request, filter, token, offset, limit):
      return await SessionAnswer(
        request: request,
        result: page(
          filter: filter,
          token: token,
          offset: offset,
          limit: limit,
        ),
      )
    case let .tags(request, filter):
      let result: RegistryResult
      do {
        let view = try await ledger.snapshot(filter)
        result = await .tags(view.currentTags, refusals: writtenDown(view.refusals))
      } catch { result = await say(LedgerFailure.storage(error)) }
      return SessionAnswer(request: request, result: result)
    case let .wait(request, value, milliseconds):
      guard let id = DispatchID(value) else {
        return await SessionAnswer(request: request, result: say(LedgerFailure.invalidID))
      }
      let waited = await waits.wait(for: id, bound: .milliseconds(milliseconds))
      return SessionAnswer(request: request, result: .waited(waited))
    case .sessionRoles, .startCorrelated, .cancelCorrelated, .output, .backends, .backendModels,
         .backendProve,
         .start, .cancel, .declare, .conversation, .conversationStatus, .showed, .followUp,
         .noteTask, .readTask, .endTask, .stopTask, .retireIfAlone:
      return nil
    }
  }

  private func page(
    filter: LedgerFilter, token requested: String?, offset: Int?, limit: Int,
  ) async -> RegistryResult {
    guard limit > 0 else { return await say(LedgerFailure.invalidLimit) }
    if requested?.hasPrefix("keyset:") == true {
      do {
        let view = try await ledger.traverse(
          filter,
          cursor: requested == "keyset:" ? nil : requested,
          limit: limit,
        )
        return await .listed(
          token: view.cursor ?? "",
          records: view.records,
          nextOffset: view.cursor == nil ? nil : 1,
          refusals: writtenDown(view.refusals),
        )
      } catch {
        return await say(DaemonRefusal.cursorInvalid(
          "invalid continuation or ledger read: \(error)",
        ))
      }
    }
    if let requested {
      guard requested == token, !requested.isEmpty, let snapshot else {
        return await say(Self.snapshotGone)
      }
      let supplied = try? WireCoder().encode(filter)
      let unrestricted = try? WireCoder().encode(LedgerFilter())
      guard supplied == capturedFilter || supplied == unrestricted else {
        return await say(DaemonRefusal.cursorInvalid("snapshot filters cannot change"))
      }
      return await page(snapshot, token: requested, offset: offset ?? 0, limit: limit)
    }
    guard offset == nil else { return await say(LedgerFailure.invalidOffset) }
    do {
      let captured = try await ledger.snapshot(filter)
      guard !closed, !Task.isCancelled else { return await say(Self.snapshotGone) }
      let capturedToken = UUID().uuidString
      capturedFilter = (try? WireCoder().encode(filter)) ?? []
      snapshot = captured
      token = capturedToken
      for refusal in captured.refusals {
        await writeDown(refusal)
      }
      return await page(captured, token: capturedToken, offset: 0, limit: limit)
    } catch { return await say(LedgerFailure.storage(error)) }
  }

  private func page(
    _ view: LedgerSnapshot,
    token: String,
    offset: Int,
    limit: Int,
  ) async -> RegistryResult {
    do {
      let page = try view.page(offset: offset, limit: limit)
      return .listed(
        token: token,
        records: page.records,
        nextOffset: page.nextOffset,
        refusals: view.refusals.map(\.said),
      )
    } catch { return await say(error) }
  }

  /// The refusals one read met, each written down where it was met. A page
  /// of a snapshot already held repeats its snapshot's refusals and writes
  /// nothing more.
  private func writtenDown(_ refusals: [RecordStoreFailure]) async -> [SaidFailure] {
    for refusal in refusals {
      await writeDown(refusal)
    }
    return refusals.map(\.said)
  }

  /// A snapshot token this connection does not hold, or a snapshot taken as
  /// the connection closed.
  private static let snapshotGone = DaemonRefusal.cursorInvalid(
    "daemon snapshot is no longer available",
  )
}

// @use-case:end registry.cross-process.a-failure-crosses-as-a-word-and-an-id#registry-reader
