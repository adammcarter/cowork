import Testing
@testable import CoworkConfig

@Suite("config.loading.a-standing-file-stays-beneath-the-workspace")
struct AStandingFileStaysBeneathTheWorkspaceTests {
  // @use-case:config.loading.a-standing-file-stays-beneath-the-workspace#unit-tests.unsafe-standing-templates-refuse-by-path
  @Test(arguments: [
    "/tmp/owner",
    "relative/file",
    "{workspace}",
    "{workspace}/",
    "{workspace}//file",
    "{workspace}/file/",
    "{workspace}/./file",
    "{workspace}/../file",
    "{workspace}/a/../file",
    "{workspace}/a/./file",
    "{workspace}/{model}/file",
    "{workspace}/file\0suffix",
    "",
  ])
  func `unsafe standing templates refuse by path`(template: String) {
    let outcome = V1Loader().load(document(template))
    #expect(outcome.refusals.count == 1)
    #expect(outcome.refusals.first?.path == "cli.c.standing_file")
  }

  // @use-case:end config.loading.a-standing-file-stays-beneath-the-workspace#unit-tests.unsafe-standing-templates-refuse-by-path

  // @use-case:config.loading.a-standing-file-stays-beneath-the-workspace#unit-tests.workspace-relative-templates-load
  @Test(arguments: [
    "{workspace}/.cowork-standing.md",
    "{workspace}/nested/standing.md",
    "{workspace}/deep/nested/standing.md",
    "{workspace}/a space/指示.md",
  ])
  func `workspace relative templates load`(template: String) {
    let outcome = V1Loader().load(document(template))
    #expect(outcome.refusals.isEmpty)
    #expect(outcome.configuration?.clis["c"]?.standingFile == template)
  }
  // @use-case:end config.loading.a-standing-file-stays-beneath-the-workspace#unit-tests.workspace-relative-templates-load
}

private extension AStandingFileStaysBeneathTheWorkspaceTests {
  func document(_ template: String) -> [String: ConfigValue] {
    [
      "schema": .integer(1),
      "cli": .table([
        "c": .table([
          "executable": .string("/bin/c"),
          "args": .array([.string("{task}")]),
          "task_delivery": .string("argv"),
          "approval": .string("auto"),
          "output": .string("raw"),
          "verdict": .string("exit_code"),
          "standing_file": .string(template),
        ]),
      ]),
    ]
  }
}
