import CoworkConfig
import CoworkContract
import Testing
import TestSupport
@testable import CoworkWorkers

/// A row and a request become the exact words typed at the shell. Nothing is
/// started; the launcher does that with what this says.
@Suite("workers.invocation.a-workspace-goes-into-args-or-becomes-the-directory")
struct AWorkspaceGoesIntoArgsOrBecomesTheDirectoryTests {
  let builder: any InvocationBuilding = InvocationBuilder()

  // @use-case:workers.invocation.a-workspace-goes-into-args-or-becomes-the-directory#unit-tests.a-granted-workspace-goes-into-workspace-args-when-the-row-has-them
  @Test func `a granted workspace goes into workspace_args when the row has them`() throws {
    var row = Self.row()
    row.workspaceArgs = ["--cwd", "{workspace}"]
    let line = try builder.build(
      row,
      for: InvocationRequest(task: "t", workspace: "/private/var/w"),
    )
    #expect(line.arguments == ["-p", "t", "--cwd", "/private/var/w"])
    #expect(line.workingDirectory == nil, "said in args, so not also the directory")
  }

  // @use-case:end workers.invocation.a-workspace-goes-into-args-or-becomes-the-directory#unit-tests.a-granted-workspace-goes-into-workspace-args-when-the-row-has-them

  // @use-case:workers.invocation.a-workspace-goes-into-args-or-becomes-the-directory#unit-tests.a-granted-workspace-becomes-the-working-directory-when-the-row-has-no-workspace-args
  @Test func `a granted workspace becomes the working directory when the row has no workspace_args`(
  ) throws {
    let line = try builder.build(
      Self.row(),
      for: InvocationRequest(task: "t", workspace: "/private/var/w"),
    )
    #expect(line.arguments == ["-p", "t"])
    #expect(line.workingDirectory == "/private/var/w")
  }
  // @use-case:end workers.invocation.a-workspace-goes-into-args-or-becomes-the-directory#unit-tests.a-granted-workspace-becomes-the-working-directory-when-the-row-has-no-workspace-args
}

// MARK: - Helpers

private extension AWorkspaceGoesIntoArgsOrBecomesTheDirectoryTests {
  static let request = InvocationRequest(task: "t")

  static func row() -> CLI {
    CLI(
      executable: "/bin/c",
      args: ["-p", "{task}"],
      taskDelivery: .argv,
      output: .raw,
      verdict: .exitCode,
    )
  }
}
