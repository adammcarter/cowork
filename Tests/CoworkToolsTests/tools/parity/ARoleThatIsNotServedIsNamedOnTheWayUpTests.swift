import CoworkConfig
import CoworkDaemon
import CoworkMCP
import CoworkRecords
import CoworkToolKit
import Foundation
import Testing
import TestSupport
@testable import CoworkTools

/// A role silently dropped is a tool the caller cannot find, with nothing
/// anywhere saying it was meant to be there.
@Suite("tools.parity.a-role-that-is-not-served-is-named-on-the-way-up")
struct ARoleThatIsNotServedIsNamedOnTheWayUpTests {
  // @use-case:tools.parity.a-role-that-is-not-served-is-named-on-the-way-up#unit-tests.the-refused-file-is-named-in-the-sessions-diagnostics-once
  @Test func `the refused file is named in the sessions diagnostics, once`() async throws {
    let snapshot = try Self.snapshot()
    #expect(snapshot.roles.map(\.toolName) == ["role_good"])
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.sessionRoles(snapshot))
    let diagnostics = SessionDiagnostics(daemon: daemon, session: "s")

    let first = await diagnostics.sample().map(\.data)
    let refusals = first.filter { $0["event"] == "role.refused" }
    #expect(refusals.count == 1)
    let refusal = try #require(refusals.first)
    #expect(refusal["note"].string?.contains("bad.role") == true)
    #expect(refusal["kind"] == "role.file_refused")
    #expect(refusal["note"].string?.contains("role.malformed") == true)

    let second = await diagnostics.sample().map(\.data)
    #expect(second.allSatisfy { $0["event"] != "role.refused" })
  }

  // @use-case:end tools.parity.a-role-that-is-not-served-is-named-on-the-way-up#unit-tests.the-refused-file-is-named-in-the-sessions-diagnostics-once

  // @use-case:tools.parity.a-role-that-is-not-served-is-named-on-the-way-up#unit-tests.the-file-name-is-a-framed-value-and-never-the-event-word
  @Test func `the file name is a framed value and never the event word`() async throws {
    let daemon = MemoryToolDaemon()
    try await daemon.setResult(.sessionRoles(Self.snapshot()))
    let events = await SessionDiagnostics(daemon: daemon, session: "s").sample()
    let refusal = try #require(events.first { $0.data["event"] == "role.refused" })
    #expect(refusal.data["event"] == "role.refused")
    #expect(refusal.level == .warning)
    // The whole diagnostic still encodes as one object, so nothing a filename
    // carries can end a line and start one of cowork's.
    #expect((try? refusal.data.bytes()) != nil)
  }

  // @use-case:end tools.parity.a-role-that-is-not-served-is-named-on-the-way-up#unit-tests.the-file-name-is-a-framed-value-and-never-the-event-word

  // @use-case:tools.parity.a-role-that-is-not-served-is-named-on-the-way-up#unit-tests.the-other-roles-are-still-served
  @Test func `the other roles are still served`() throws {
    let snapshot = try Self.snapshot()
    let tools = roleTools(snapshot.roles, daemon: MemoryToolDaemon(), session: "s")
    #expect(tools.map(\.name) == ["role_good"])
  }

  // @use-case:end tools.parity.a-role-that-is-not-served-is-named-on-the-way-up#unit-tests.the-other-roles-are-still-served

  // @use-case:tools.parity.a-role-that-is-not-served-is-named-on-the-way-up#unit-tests.nothing-is-said-when-every-file-was-read-or-when-the-ask-faults
  @Test func `nothing is said when every file was read, or when the ask faults`() async throws {
    let clean = MemoryToolDaemon()
    try await clean.setResult(.sessionRoles(Self.emptySnapshot()))
    #expect(await SessionDiagnostics(daemon: clean, session: "s").sample()
      .allSatisfy { $0.data["event"] != "role.refused" })

    let faulting = MemoryToolDaemon()
    await faulting.setResult(.failed(SessionFailure.unexpectedAnswer.said))
    #expect(await SessionDiagnostics(daemon: faulting, session: "s").sample()
      .allSatisfy { $0.data["event"] != "role.refused" })
  }
  // @use-case:end tools.parity.a-role-that-is-not-served-is-named-on-the-way-up#unit-tests.nothing-is-said-when-every-file-was-read-or-when-the-ask-faults
}

private extension ARoleThatIsNotServedIsNamedOnTheWayUpTests {
  /// A role directory with nothing in it: every file was read, because none was.
  static func emptySnapshot() throws -> RoleSnapshot {
    let root = try TemporaryRoot()
    let directory = root.url.appending(path: "roles")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return RoleFiles().read(directory: directory.path, project: false)
  }

  /// One role directory holding a file cowork will not serve and one it will.
  static func snapshot() throws -> RoleSnapshot {
    let root = try TemporaryRoot()
    let directory = root.url.appending(path: "roles")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try "this is not a role at all".write(
      to: directory.appending(path: "bad.role"),
      atomically: true,
      encoding: .utf8,
    )
    try "name = \"good\"\ndescription = \"Good\"\n---\nDo the work".write(
      to: directory.appending(path: "good.role"),
      atomically: true,
      encoding: .utf8,
    )
    return RoleFiles().read(directory: directory.path, project: false)
  }
}
