import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Testing
import TestSupport

@Suite("tools.listing.filters-keep-exact-scope-and-spelling")
struct FiltersKeepExactScopeAndSpellingTests {
  // @use-case:tools.listing.filters-keep-exact-scope-and-spelling#unit-tests.translates-exact-filters
  @Test(arguments: ["global", "session"])
  func `translates exact filters`(scope: String) async {
    let rig = ToolsRig()
    _ = await rig.call("dispatch_list", arguments: [
      "scope": JSON.string(scope), "backend": "", "tag": "é", "state": "running",
      "id": JSON.string(ToolsRig.id),
      "task": "Straße",
      "workspace": .null,
    ])
    let filters = await rig.daemon.filters
    #expect(filters.count == 1)
    #expect(filters.first?.backend == String())
    #expect(filters.first?.tag?.utf8.elementsEqual("é".utf8) == true)
    #expect(filters.first?.session == (scope == "session" ? "session-one" : nil))
    #expect(filters.first?.state == .running)
    #expect(filters.first?.task == "Straße")
    if case .none? = filters.first?.workspace {} else {
      Issue.record("null workspace was lost")
    }
    await rig.close()
  }

  // @use-case:end tools.listing.filters-keep-exact-scope-and-spelling#unit-tests.translates-exact-filters

  // @use-case:tools.listing.filters-keep-exact-scope-and-spelling#unit-tests.invalid-filters
  @Test(arguments: [
    JSON.object([:]),
    ["scope": "GLOBAL"],
    ["scope": "global", "state": "imaginary"],
    ["scope": "global", "task": ""],
    ["scope": "global", "task": .string(String(repeating: "a", count: 2049))],
    ["scope": "global", "workspace": 1],
  ])
  func `invalid filters`(args: JSON) async {
    let rig = ToolsRig()
    #expect(await rig.call("dispatch_list", arguments: args)["result"]["isError"] == true)
    #expect(await rig.daemon.askNames.isEmpty)
    await rig.close()
  }
  // @use-case:end tools.listing.filters-keep-exact-scope-and-spelling#unit-tests.invalid-filters
}
