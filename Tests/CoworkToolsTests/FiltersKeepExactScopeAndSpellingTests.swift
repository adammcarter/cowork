import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit

//: @use-case:tools.listing.filters_keep_exact_scope_and_spelling
import CoworkTools
import CoworkTransport
import Testing
import TestSupport

@Suite("tools.listing.filters_keep_exact_scope_and_spelling")
struct FiltersKeepExactScopeAndSpellingTests {
  @Test(arguments: ["global", "session"])
  func `translates exact filters`(scope: String) async {
    let rig = ToolsRig()
    _ = await rig.call("dispatch_list", arguments: [
      "scope": JSON.string(scope), "backend": "", "tag": "é", "state": "running",
      "id": JSON.string(ToolsRig.id),
    ])
    let filters = await rig.daemon.filters
    #expect(filters.count == 1)
    #expect(filters.first?.backend == String())
    #expect(filters.first?.tag?.utf8.elementsEqual("é".utf8) == true)
    #expect(filters.first?.session == (scope == "session" ? "session-one" : nil))
    #expect(filters.first?.state == .running)
    await rig.close()
  }

  @Test(arguments: [
    JSON.object([:]),
    ["scope": "GLOBAL"],
    ["scope": "global", "state": "imaginary"]
  ])
  func `invalid filters`(args: JSON) async {
    let rig = ToolsRig()
    #expect(await rig.call("dispatch_list", arguments: args)["result"]["isError"] == true)
    #expect(await rig.daemon.askNames.isEmpty)
    await rig.close()
  }
}

//: @use-case:end tools.listing.filters_keep_exact_scope_and_spelling
