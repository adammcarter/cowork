//: @use-case:tools.status.a_grant_says_what_it_bought
import CoworkRecords
import CoworkToolKit
import Foundation
import Testing
import TestSupport

@Suite("tools.status.a_grant_says_what_it_bought")
struct AGrantSaysWhatItBoughtTests {
  @Test func `a CLI grant reports the path and what it bought`() async {
    let fields = await Self.status(Self.facts(workspace: "/work"))
    #expect(fields["workspace"] == "/work")
    #expect(fields["workspace-semantics"] == "cwd_only")
  }

  @Test func `a dispatch granted nothing is given no word for a boundary`() async {
    let fields = await Self.status(Self.facts(workspace: nil))
    #expect(fields["workspace"] == .null)
    // Silence, rather than a boundary word applied to no boundary.
    #expect(fields["workspace-semantics"] == nil)
  }

  @Test func `an endpoint dispatch holds no grant and reports none`() async {
    let fields = await Self.status(Self.facts(workspace: nil, provider: "p"))
    #expect(fields["workspace-semantics"] == nil)
  }

  @Test func `naming a model does not promote a CLI grant to a confined one`() async {
    let fields = await Self.status(Self.facts(workspace: "/work", model: "some-model"))
    #expect(fields["model"] == "some-model")
    #expect(fields["workspace-semantics"] == "cwd_only")
  }

  @Test func `a record written before routes were stored says nothing either`() async {
    let rig = ToolsRig()
    await rig.daemon.setResult(.status(ToolsRig.record))
    let status = await rig.call("dispatch_status", arguments: ["id": .string(ToolsRig.id)])
    #expect(status["result"]["structuredContent"]["workspace-semantics"] == nil)
    await rig.close()
  }
}

private extension AGrantSaysWhatItBoughtTests {
  static func facts(
    workspace: String?,
    model: String? = nil,
    provider: String? = nil,
  ) -> LaunchFacts {
    LaunchFacts(
      model: model,
      workspace: workspace,
      backendFingerprint: "fp",
      workers: "off",
      provider: provider,
    )
  }

  static func status(_ facts: LaunchFacts) async -> JSON {
    let rig = ToolsRig()
    var record = ToolsRig.record
    record.launchFacts = facts
    await rig.daemon.setResult(.status(record))
    let status = await rig.call("dispatch_status", arguments: ["id": .string(ToolsRig.id)])
    await rig.close()
    return status["result"]["structuredContent"]
  }
}

//: @use-case:end tools.status.a_grant_says_what_it_bought
