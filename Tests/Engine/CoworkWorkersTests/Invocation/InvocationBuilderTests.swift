import CoworkConfig
import Testing
import TestSupport
@testable import CoworkWorkers

/// A row and a request become the exact words typed at the shell. Nothing is
/// started; the launcher does that with what this says.
struct InvocationBuilderTests {
  let builder: any InvocationBuilding = InvocationBuilder()

  @Test func `the minimal row builds its args with the task in the one {task} slot`() throws {
    let line = try builder.build(Self.row(), for: InvocationRequest(task: "say hi"))
    #expect(line.executable == "/bin/c")
    #expect(line.arguments == ["-p", "say hi"])
    #expect(line.workingDirectory == nil)
    #expect(line.stdinTask == nil)
    #expect(line.standingFile == nil)
  }

  @Test(arguments: Hostile.strings.filter { !$0.isEmpty })
  func `the task occupies exactly one argument whatever it holds`(task: String) throws {
    let line = try builder.build(Self.row(), for: InvocationRequest(task: task))
    #expect(line.arguments == ["-p", task])
  }

  @Test func `an empty task is refused, because it is a dispatch with nothing to do`() {
    #expect(throws: InvocationRefusal.emptyTask) { try builder.build(
      Self.row(),
      for: InvocationRequest(task: ""),
    ) }
  }

  @Test func `a tilde executable is the user's home, and nothing else is expanded`() throws {
    var row = Self.row()
    row.executable = "~/.local/bin/c"
    #expect(try builder.build(row, for: Self.request).executable.hasSuffix("/.local/bin/c"))
    #expect(try !(builder.build(row, for: Self.request).executable.hasPrefix("~")))
    row.executable = "/opt/~/c"
    #expect(try builder.build(row, for: Self.request).executable == "/opt/~/c")
    row.executable = "$HOME/c"
    #expect(try builder.build(row, for: Self.request).executable == "$HOME/c")
  }

  // MARK: Model, effort, workspace, resume

  @Test func `model and effort args are appended, filled, only when asked for`() throws {
    var row = Self.row()
    row.modelArgs = ["--model", "{model}"]
    row.effortArgs = ["--effort={effort}"]
    #expect(try builder.build(row, for: InvocationRequest(task: "t")).arguments == ["-p", "t"])
    let both = try builder.build(
      row,
      for: InvocationRequest(task: "t", model: "opus", effort: "high"),
    )
    #expect(both.arguments == ["-p", "t", "--model", "opus", "--effort=high"])
    let onlyModel = try builder.build(row, for: InvocationRequest(task: "t", model: "opus"))
    #expect(onlyModel.arguments == ["-p", "t", "--model", "opus"])
  }

  @Test func `a row without model_args refuses a model, and likewise effort and resume`() {
    let row = Self.row()
    #expect(throws: InvocationRefusal.rowTakesNoModel) {
      try builder.build(row, for: InvocationRequest(task: "t", model: "m"))
    }
    #expect(throws: InvocationRefusal.rowTakesNoEffort) {
      try builder.build(row, for: InvocationRequest(task: "t", effort: "high"))
    }
    #expect(throws: InvocationRefusal.rowCannotResume) {
      try builder.build(row, for: InvocationRequest(task: "t", resume: "s_1"))
    }
  }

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

  @Test func `a granted workspace becomes the working directory when the row has no workspace_args`(
  ) throws {
    let line = try builder.build(
      Self.row(),
      for: InvocationRequest(task: "t", workspace: "/private/var/w"),
    )
    #expect(line.arguments == ["-p", "t"])
    #expect(line.workingDirectory == "/private/var/w")
  }

  @Test func `a follow-up uses resume_args in place of args, and still takes model and effort`(
  ) throws {
    var row = Self.row()
    row.resumeArgs = ["--resume", "{resume}"]
    row.continuationField = "session_id"
    row.modelArgs = ["-m", "{model}"]
    let line = try builder.build(
      row,
      for: InvocationRequest(task: "more", model: "opus", resume: "s_9"),
    )
    #expect(
      line.arguments == ["--resume", "s_9", "-m", "opus"],
      "argv delivery with no {task} slot in resume_args: the task is not spliced in",
    )
  }

  // MARK: Task delivery

  @Test(arguments: [TaskDelivery.stdinRaw, .stdinJSONStreamUser])
  func `a stdin row keeps the task out of argv and hands it to the launcher`(
    delivery: TaskDelivery,
  ) throws {
    var row = Self.row()
    row.args = ["-p", "--input-format", "stream-json"]
    row.taskDelivery = delivery
    let line = try builder.build(row, for: InvocationRequest(task: "the task"))
    #expect(line.arguments == ["-p", "--input-format", "stream-json"])
    #expect(line.stdinTask == "the task")
  }

  @Test func `only a whole {task} element is replaced; {task} inside a word is left`() throws {
    var row = Self.row()
    row.args = ["--prefix={task}", "{task}", "{task}-suffix"]
    let line = try builder.build(row, for: InvocationRequest(task: "T"))
    #expect(line.arguments == ["--prefix={task}", "T", "{task}-suffix"])
  }

  // MARK: The standing file

  @Test func `a standing file is named from its template and its args appended, filled`() throws {
    var row = Self.row()
    row.standingFile = "{workspace}/.cowork-standing.md"
    row.standingArgs = ["--append-system-prompt-file", "{standing_file}"]
    let line = try builder.build(
      row,
      for: InvocationRequest(task: "t", workspace: "/private/var/w"),
    )
    #expect(line.standingFile == "/private/var/w/.cowork-standing.md")
    #expect(line.arguments == [
      "-p",
      "t",
      "--append-system-prompt-file",
      "/private/var/w/.cowork-standing.md",
    ])
    #expect(line.workingDirectory == "/private/var/w")
  }

  @Test func `order is the row's order: args, model, effort, workspace, standing`() throws {
    var row = Self.row()
    row.args = ["{task}"]
    row.modelArgs = ["M{model}"]
    row.effortArgs = ["E{effort}"]
    row.workspaceArgs = ["W{workspace}"]
    row.standingFile = "S"
    row.standingArgs = ["F{standing_file}"]
    let line = try builder.build(
      row,
      for: InvocationRequest(task: "t", model: "m", effort: "e", workspace: "/w"),
    )
    #expect(line.arguments == ["t", "Mm", "Ee", "W/w", "FS"])
  }

  @Test func `a token with no value in this dispatch is left visible, never blanked`() throws {
    var row = Self.row()
    row.args = ["-p", "{task}", "--session={resume}"]
    let line = try builder.build(row, for: InvocationRequest(task: "t"))
    #expect(line.arguments == ["-p", "t", "--session={resume}"])
  }
}

// MARK: - Helpers

private extension InvocationBuilderTests {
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
