import CoworkConfig
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

/// The four hints are what a client reads to decide what to auto-approve and
/// what to put in front of a person, so a wrong one has consequences a wrong
/// description does not.
///
/// They used to be set per FAMILY: one set for every read tool, one for every
/// write tool. Twelve write tools do not behave alike just because they are
/// registered together — `backend_models` lists catalogues and was advertised
/// as a write, `dispatch_output` reads bytes off disk and was advertised as
/// reaching the open world.
///
/// These tests hold the hints to RULES rather than to a second copy of the
/// table, which would only ever agree with itself.
struct EveryToolDeclaresWhatItDoesTests {
  @Test func `every tool declares all four hints`() throws {
    for tool in try Self.coreTools() {
      let annotations = tool.schema["annotations"]
      for hint in ["readOnlyHint", "destructiveHint", "idempotentHint", "openWorldHint"] {
        #expect(annotations[hint].boolean != nil, "\(tool.name) does not declare \(hint)")
      }
    }
  }

  /// A host may auto-approve on `readOnlyHint`. A tool claiming it while also
  /// claiming to destroy something is telling that host two different things.
  @Test func `nothing is read-only and destructive at once`() throws {
    for tool in try Self.coreTools() {
      let annotations = tool.schema["annotations"]
      if annotations["readOnlyHint"].boolean == true {
        #expect(
          annotations["destructiveHint"].boolean == false,
          "\(tool.name) claims to be read-only and destructive",
        )
      }
    }
  }

  /// Reading the same thing twice gives the same answer, so a read-only tool
  /// that says it is not idempotent is describing something else.
  @Test func `a read-only tool is idempotent`() throws {
    for tool in try Self.coreTools() {
      let annotations = tool.schema["annotations"]
      if annotations["readOnlyHint"].boolean == true {
        #expect(
          annotations["idempotentHint"].boolean == true,
          "\(tool.name) is read-only but claims calling it twice differs",
        )
      }
    }
  }

  /// The tools that spend money or start a process. Spelled out here rather
  /// than asked of the table, so moving one silently fails this.
  @Test(arguments: ["dispatch_start", "dispatch_resume", "backend_prove"])
  func `a tool that starts work says so`(name: String) throws {
    let tool = try #require(try Self.coreTools().first { $0.name == name })
    let annotations = tool.schema["annotations"]
    #expect(
      annotations["readOnlyHint"].boolean == false,
      "\(name) starts work; it is not read-only",
    )
    #expect(annotations["openWorldHint"].boolean == true, "\(name) runs something outside cowork")
    #expect(
      annotations["idempotentHint"].boolean == false,
      "\(name) starting twice starts two, and neither is taken back",
    )
  }

  /// Ending a run destroys no data, and destroys its future. A host must be
  /// told, because auto-approving this is auto-approving the end of work
  /// somebody is paying for.
  @Test(arguments: ["dispatch_cancel", "dispatch_finish", "finish"])
  func `a tool that ends work says so`(name: String) throws {
    let tool = try #require(try Self.coreTools().first { $0.name == name })
    #expect(
      tool.schema["annotations"]["destructiveHint"].boolean == true,
      "\(name) ends a run and does not say it is destructive",
    )
  }

  /// The two that read but have to ask the outside world to answer.
  @Test func `reading the catalogue is read-only even though it leaves the machine`() throws {
    let tool = try #require(try Self.coreTools().first { $0.name == "backend_models" })
    let annotations = tool.schema["annotations"]
    #expect(annotations["readOnlyHint"].boolean == true, "listing models changes nothing")
    #expect(annotations["openWorldHint"].boolean == true, "the answer can come from the backend")
  }

  /// Reading a worker's own output is local: bytes cowork already wrote down.
  @Test func `reading output does not reach the open world`() throws {
    let tool = try #require(try Self.coreTools().first { $0.name == "dispatch_output" })
    let annotations = tool.schema["annotations"]
    #expect(annotations["readOnlyHint"].boolean == true)
    #expect(annotations["openWorldHint"].boolean == false, "the bytes are already on disk")
  }

  @Test func `the wire carries the hints`() async throws {
    let rig = ToolsRig()
    let tools = try #require(await rig.request("tools/list")["result"]["tools"].array)
    #expect(!tools.isEmpty)
    for tool in tools {
      let name = tool["name"].string ?? "?"
      #expect(
        tool["annotations"]["readOnlyHint"].boolean != nil,
        "\(name) reaches a client with no hints",
      )
    }
    await rig.close()
  }
}

private extension EveryToolDeclaresWhatItDoesTests {
  static func coreTools() throws -> [any ToolHandling] {
    let daemon = MemoryToolDaemon()
    return readTools(daemon: daemon, session: "session-one")
      + writeTools(daemon: daemon, session: "session-one")
      + childTools(daemon: daemon, environment: ["COWORK_DISPATCH_ID": ToolsRig.id])
  }
}
