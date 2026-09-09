//: @use-case:registry.ledger.task_and_workspace_membership
import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

@Suite("registry.ledger.task_and_workspace_membership")
struct TaskAndWorkspaceMembershipTests {
  @Test func membership() {
    var record = WaitStage.record(WaitStage.mint())
    record.task = "Build STRASSE café"
    record.launchFacts = LaunchFacts(workspace: "/é", backendFingerprint: "", workers: "attached")
    #expect(LedgerFilter(task: "straße cafe\u{301}", workspace: .exact("/é"))
      .membership(record) == .confirmed)
    #expect(LedgerFilter(workspace: .exact("/e\u{301}")).membership(record) == .excluded)
    #expect(LedgerFilter(workspace: LedgerWorkspace.none).membership(record) == .excluded)
    record.task = nil
    record.launchFacts = nil
    #expect(LedgerFilter(task: "x", workspace: LedgerWorkspace.none)
      .membership(record) == .unknown([
        "task",
        "workspace",
      ]))
    #expect(LedgerFilter(backend: "different", task: "x").membership(record) == .excluded)
  }
}

//: @use-case:end registry.ledger.task_and_workspace_membership
