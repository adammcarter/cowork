import CoworkRecords
import CoworkRegistry
import CoworkTransport
import Foundation

actor RegistryReader: RegistryAnswering {
  private let ledger: any LedgerReading
  private let waits: any Waiting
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

  init(ledger: any LedgerReading, waits: any Waiting) {
    self.ledger = ledger
    self.waits = waits
  }

  func answer(_ ask: SessionAsk) async -> SessionAnswer? {
    guard !closed, !Task.isCancelled else { return nil }
    guard RegistryInput.valid(ask) else {
      return SessionAnswer(
        request: ClientExcerpt.of(RegistryInput.request(ask) ?? ""),
        result: .malformed("invalid registry request"),
      )
    }
    switch ask {
    case let .status(request, id):
      let result: RegistryResult
      do {
        result = try await .status(ledger.status(id))
      } catch {
        result = .refused(error)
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
        result = .tags(view.currentTags, refusals: view.refusals)
      } catch { result = .refused(.storage(error)) }
      return SessionAnswer(request: request, result: result)
    case let .wait(request, value, milliseconds):
      guard let id = DispatchID(value) else {
        return SessionAnswer(request: request, result: .refused(.invalidID))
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
    guard limit > 0 else { return .refused(.invalidLimit) }
    if requested?.hasPrefix("keyset:") == true {
      do {
        let view = try await ledger.traverse(
          filter,
          cursor: requested == "keyset:" ? nil : requested,
          limit: limit,
        )
        return .listed(
          token: view.cursor ?? "",
          records: view.records,
          nextOffset: view.cursor == nil ? nil : 1,
          refusals: view.refusals,
        )
      } catch { return .malformed("cursorInvalid: invalid continuation or ledger read: \(error)") }
    }
    if let requested {
      guard requested == token, !requested.isEmpty, let snapshot else { return .invalidSnapshot }
      let supplied = try? WireCoder().encode(filter)
      let unrestricted = try? WireCoder().encode(LedgerFilter())
      guard supplied == capturedFilter || supplied == unrestricted else {
        return .malformed("snapshot filters cannot change")
      }
      return page(snapshot, token: requested, offset: offset ?? 0, limit: limit)
    }
    guard offset == nil else { return .refused(.invalidOffset) }
    do {
      let captured = try await ledger.snapshot(filter)
      guard !closed, !Task.isCancelled else { return .invalidSnapshot }
      let capturedToken = UUID().uuidString
      capturedFilter = (try? WireCoder().encode(filter)) ?? []
      snapshot = captured
      token = capturedToken
      return page(captured, token: capturedToken, offset: 0, limit: limit)
    } catch { return .refused(.storage(error)) }
  }

  private func page(
    _ view: LedgerSnapshot,
    token: String,
    offset: Int,
    limit: Int,
  ) -> RegistryResult {
    do {
      let page = try view.page(offset: offset, limit: limit)
      return .listed(
        token: token,
        records: page.records,
        nextOffset: page.nextOffset,
        refusals: view.refusals,
      )
    } catch { return .refused(error) }
  }
}
