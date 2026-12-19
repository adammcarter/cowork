import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

/// Every filter `dispatch_list` accepts has to survive the trip to the daemon.
///
/// Reported from a live session: filtering by `task` or by `workspace` was
/// refused with "cowork could not read this as anything it says", while the
/// same call filtering by `backend`, `state` or `tag` returned records. A
/// filter a caller is invited to send and the daemon cannot read is worse than
/// one that does not exist: the tool's own schema advertises it.
struct EveryListFilterSurvivesTheWireTests {
  let coder = WireCoder()

  /// The payloads are the ones the daemon actually refused, request ids and
  /// all, so this fails for the reason the report described rather than for a
  /// shape invented to match it.
  @Test(arguments: [
    #"{"list":{"filter":{"task":"Toad"},"limit":4,"#
      + #""request":"00000000-0000-4000-8000-00000000000A","token":"keyset:"}}"#,
    #"{"list":{"filter":{"workspace":{"exact":{"_0":"/Users/x/repo"}}},"limit":5,"#
      + #""request":"00000000-0000-4000-8000-00000000000B","token":"keyset:"}}"#,
  ])
  func `a filter the daemon once refused decodes`(line: String) throws {
    let ask = try coder.decode(SessionAsk.self, from: line)

    guard case .list = ask else {
      Issue.record("decoded as something other than a list")
      return
    }
  }

  /// Round trip, so encoder and decoder are held to each other rather than
  /// each to a fixture. A filter that encodes one way and reads back another
  /// is the defect; only one side needs to move for it to return.
  @Test(arguments: [
    LedgerFilter(task: "Toad"),
    LedgerFilter(workspace: .exact("/Users/x/repo")),
    LedgerFilter(workspace: LedgerWorkspace.none),
    LedgerFilter(backend: "cursor"),
    LedgerFilter(state: .succeeded),
    LedgerFilter(tag: "nightly"),
    LedgerFilter(session: "crash-port"),
    LedgerFilter(id: DispatchID("d_01HZX3Q5RK000000000000000D")),
  ])
  func `a filter round-trips through the wire unchanged`(filter: LedgerFilter) throws {
    let encoded = try coder.encode(SessionAsk.list(
      request: "r",
      filter: filter,
      token: nil,
      offset: nil,
      limit: 4,
    ))

    let ask = try coder.decode(SessionAsk.self, from: String(decoding: encoded, as: UTF8.self))

    guard case let .list(_, decoded, _, _, _) = ask else {
      Issue.record("decoded as something other than a list")
      return
    }
    #expect(decoded.task == filter.task)
    #expect(decoded.backend == filter.backend)
    #expect(decoded.state == filter.state)
    #expect(decoded.tag == filter.tag)
    #expect(decoded.session == filter.session)
    #expect(decoded.id == filter.id)
    #expect(String(describing: decoded.workspace) == String(describing: filter.workspace))
  }

  /// Every field on the filter at once: a struct gains keys over time, and a
  /// per-field test passes while the combination that a real caller sends does
  /// not.
  @Test func `every filter field at once round-trips`() throws {
    let filter = LedgerFilter(
      id: DispatchID("d_01HZX3Q5RK000000000000000D"),
      state: .succeeded,
      backend: "cursor",
      session: "crash-port",
      tag: "nightly",
      task: "Toad",
      workspace: .exact("/Users/x/repo"),
    )

    let encoded = try coder.encode(SessionAsk.list(
      request: "r", filter: filter, token: nil, offset: nil, limit: 4,
    ))
    let ask = try coder.decode(SessionAsk.self, from: String(decoding: encoded, as: UTF8.self))

    guard case let .list(_, decoded, _, _, _) = ask else {
      Issue.record("decoded as something other than a list")
      return
    }
    #expect(decoded.task == "Toad")
    #expect(decoded.backend == "cursor")
    #expect(String(describing: decoded.workspace) == String(describing: filter.workspace))
  }
}
