import CoworkConfig
import CoworkDaemon
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("tools.parity.role-tools")
struct RoleToolsTests {
  // @use-case:tools.parity.role-tools#unit-tests.binary-takes-roles-from-daemon-without-rereading-a-broken-file
  @Test func `binary takes roles from daemon without rereading a broken file`() async throws {
    let root = try TemporaryRoot()
    let path = root.configuration
    try "schema = 9".write(toFile: path, atomically: true, encoding: .utf8)
    let daemon = MemoryToolDaemon()
    try "name = \"review\"\ndescription = \"Review\"\n---\nReview code".write(
      to: root.url.appending(path: "review.role"), atomically: true, encoding: .utf8,
    )
    let snapshot = try JSONDecoder().decode(RoleSnapshot.self, from: JSONEncoder().encode(
      RoleFiles().read(directory: root.url.path, project: false),
    ))
    await daemon.setResult(.sessionRoles(snapshot))
    #expect(try await BinaryRoles.read(from: daemon).map(\.toolName) == ["role_review"])
    guard case .sessionRoles = await daemon.recordedAsks.first else {
      Issue.record("binary did not ask its attached daemon for roles")
      return
    }
    await daemon.setResult(.failed(SessionFailure.unexpectedAnswer.said))
    await #expect(throws: BinaryFailure.self) { try await BinaryRoles.read(from: daemon) }
  }

  // @use-case:end tools.parity.role-tools#unit-tests.binary-takes-roles-from-daemon-without-rereading-a-broken-file

  // @use-case:tools.parity.role-tools#unit-tests.parses-and-renders
  @Test func `parses and renders`() throws {
    let role = try RoleTemplate.parse("""
    +++
    name = "review"
    description = "Review a change"
    +++
    Review {task}
    """, project: false)
    #expect(role.toolName == "role_review")
    #expect(try role.render(task: "patch").contains("Review patch"))
    let project = try RoleTemplate.parse("""
    +++
    name = "review"
    description = "Review a change"
    +++
    Review {task}
    """, project: true)
    #expect(project.toolName != role.toolName)
  }

  // @use-case:end tools.parity.role-tools#unit-tests.parses-and-renders

  // @use-case:tools.parity.role-tools#unit-tests.malformed-refused
  @Test func `malformed refused`() {
    #expect(throws: (any Error).self) { try RoleTemplate.parse("no front matter", project: false) }
  }

  // @use-case:end tools.parity.role-tools#unit-tests.malformed-refused

  // @use-case:tools.parity.role-tools#unit-tests.legacy-role-is-dynamic-start-tool
  @Test func `legacy role is dynamic start tool`() async throws {
    let role = try RoleTemplate.parse("""
    name = "review"
    description = "Review code"
    standing = "Keep {brief} private"
    [[slot]]
    name = "brief"
    description = "What to review"
    ---
    Review {brief}
    """, project: false)
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.started(DaemonStage.id(600)))
    let tool = try #require(roleTools([role], daemon: daemon, session: "s").first)
    #expect(tool.name == "role_review")
    let description = tool.schema["description"].string ?? ""
    #expect(description.contains("Returns"))
    #expect(!description.contains("`task`"))
    for key in tool.schema["inputSchema"]["properties"].object?.keys.sorted() ?? [] {
      #expect(description.contains("`" + key + "`"))
    }
    let result = await tool.call(arguments: [
      "brief": "patch",
      "backend": "cli",
      "workspace": .null,
      "intent": "review",
    ])
    #expect(result.value["isError"] == false)
    guard case let .startCorrelated(_, launch, row) = await daemon.recordedAsks.first
    else { Issue.record("Role did not start")
      return
    }
    #expect(row == "cli")
    #expect(launch.invocation.task == "Review patch")
    #expect(launch.standingText == "Keep patch private")
  }

  // @use-case:end tools.parity.role-tools#unit-tests.legacy-role-is-dynamic-start-tool

  // @use-case:tools.parity.role-tools#unit-tests.binary-composes-only-trusted-project-roles
  @Test func `binary composes only trusted project roles`() throws {
    let root = try TemporaryRoot()
    let global = root.url.appending(path: "roles")
    let project = root.url.appending(path: "project")
    let projectRoles = project.appending(path: ".cowork/roles")
    try FileManager.default.createDirectory(at: global, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: projectRoles, withIntermediateDirectories: true)
    let text = "name = \"review\"\ndescription = \"Review\"\n---\nReview the code"
    try text.write(to: global.appending(path: "review.role"), atomically: true, encoding: .utf8)
    try text.write(
      to: projectRoles.appending(path: "review.role"),
      atomically: true,
      encoding: .utf8,
    )
    let config = root.url.appending(path: "config.toml")
    try "schema = 1".write(to: config, atomically: true, encoding: .utf8)
    let hello = SessionHello(
      processID: 900,
      workingDirectory: project.path,
      environment: [:],
      recordsPath: root.url.appending(path: "records").path,
      configurationPath: config.path,
      build: "test",
    )
    let untrusted = try RoleFiles().read(
      configuration: ConfigurationFile(at: config.path).read(),
      configurationPath: hello.configurationPath,
      workingDirectory: hello.workingDirectory,
    ).roles
    #expect(untrusted.map(\.toolName) == ["role_review"])
    try ("schema = 1\n[roles]\nprojects = [\"" + project.path + "\"]").write(
      to: config,
      atomically: true,
      encoding: .utf8,
    )
    let trusted = try RoleFiles().read(
      configuration: ConfigurationFile(at: config.path).read(),
      configurationPath: hello.configurationPath,
      workingDirectory: hello.workingDirectory,
    ).roles
    #expect(Set(trusted.map(\.toolName)) == ["role_review", "project_role_review"])
    let tools = binaryTools(daemon: MemoryToolDaemon(), session: "s", worker: nil, roles: trusted)
    #expect(tools.contains { $0.name == "project_role_review" })
    #expect(tools.contains { $0.name == "dispatch_start" })
  }
  // @use-case:end tools.parity.role-tools#unit-tests.binary-composes-only-trusted-project-roles
}
