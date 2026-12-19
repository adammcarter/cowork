import CoworkConfig
import CoworkContract
import CoworkFiles
import Foundation

/// The one builder.
///
/// Order is the row's order: `args` first, then `model_args`, `effort_args`,
/// `workspace_args` and `standing_args` when the request asks for each. A
/// follow-up carries `resume_args` separately so the launcher appends them after
/// all options. Task slots in either group are filled as a whole, or held for stdin.
public struct InvocationBuilder: InvocationBuilding {
  private let filler: any TokenFilling

  public init(filler: any TokenFilling = Substitution()) {
    self.filler = filler
  }

  public func build(
    _ row: any CLIDescribing, for request: InvocationRequest,
  ) throws(InvocationRefusal) -> Invocation {
    try build(row, for: request, session: nil)
  }

  func build(
    _ row: any CLIDescribing,
    for request: InvocationRequest,
    session: (any SessionDescribing)?,
  ) throws(InvocationRefusal) -> Invocation {
    guard !request.task.isEmpty else { throw .emptyTask }
    try Self.validateStanding(row, requested: request.hasStandingText)
    var values = TokenValues()
    values[.model] = request.model
    values[.effort] = request.effort
    values[.workspace] = request.workspace
    values[.resume] = request.resume

    var continuationArguments = try continuation(row, request, session: session)
    var arguments = try base(row, session: session) + choices(row, request)
    // A granted workspace the row cannot name in args is where the process starts.
    let workingDirectory = (row.workspaceArgs == nil ? request.workspace : nil)
      ?? request.fallbackWorkingDirectory
    // The carrier exists for every dispatch on a row that can carry one: cowork
    // has its own line to put in front of the caller's, and there may be no
    // caller prose at all.
    let standingFile = try StandingRule.of(row) == .carrier
      ? standing(row, request, &values, &arguments) : nil
    arguments = filler.fill(arguments, with: values)
    continuationArguments = filler.fill(continuationArguments, with: values)

    let stdinTask: String?
    switch row.taskDelivery {
    case .argv:
      arguments = arguments.map { $0 == Token.task.rawValue ? request.task : $0 }
      continuationArguments = continuationArguments.map {
        $0 == Token.task.rawValue ? request.task : $0
      }
      stdinTask = nil
    case .stdinRaw, .stdinJSONStreamUser:
      stdinTask = request.task
    }
    return Invocation(
      executable: Self.expandingHome(row.executable),
      arguments: arguments,
      continuationArguments: continuationArguments,
      workingDirectory: workingDirectory,
      stdinTask: stdinTask,
      standingFile: standingFile,
    )
  }

  /// Shared preflight: run before the launcher provisions or records anything.
  static func validateStanding(
    _ row: any CLIDescribing, requested: Bool,
  ) throws(InvocationRefusal) {
    guard requested else { return }
    guard let file = row.standingFile, !file.isEmpty,
          let args = row.standingArgs, !args.isEmpty else { throw .rowTakesNoStanding }
  }

  /// The same effective base on every turn.
  private func base(
    _ row: any CLIDescribing,
    session: (any SessionDescribing)?,
  ) -> [String] {
    guard let session else { return row.args }
    return session.driver == "resume-per-turn" && session.args.isEmpty
      ? row.args : session.args
  }

  private func continuation(
    _ row: any CLIDescribing,
    _ request: InvocationRequest,
    session: (any SessionDescribing)?,
  ) throws(InvocationRefusal) -> [String] {
    guard request.resume != nil else { return [] }
    guard let resumeArgs = session?.resumeArgs ?? row.resumeArgs else { throw .rowCannotResume }
    return resumeArgs
  }

  /// The arguments each choice in the request adds, refused when the row has no
  /// way to say that choice.
  private func choices(
    _ row: any CLIDescribing,
    _ request: InvocationRequest,
  ) throws(InvocationRefusal) -> [String] {
    var added: [String] = []
    if request.model != nil {
      guard let modelArgs = row.modelArgs else { throw .rowTakesNoModel }
      added += modelArgs
    }
    if request.effort != nil {
      guard let effortArgs = row.effortArgs else { throw .rowTakesNoEffort }
      added += effortArgs
    }
    if request.workspace != nil, let workspaceArgs = row.workspaceArgs {
      added += workspaceArgs
    }
    return added
  }

  /// The carrier's absolute path and its args appended.
  ///
  /// The template supplies the NAME; cowork supplies the directory. A row that
  /// spells its template some other way is refused rather than resolved against
  /// a workspace, because the whole point of the location is that the caller's
  /// prose never lands in the user's tree.
  private func standing(
    _ row: any CLIDescribing,
    _ request: InvocationRequest,
    _ values: inout TokenValues,
    _ arguments: inout [String],
  ) throws(InvocationRefusal) -> String? {
    guard let template = row.standingFile, let standingArgs = row.standingArgs else { return nil }
    guard let name = StandingFileTemplate(template) else { throw .standingFileNotATemplate }
    // A caller that supplied no directory and no prose — a capability proof —
    // gets no carrier at all rather than a refusal: there is nothing to carry.
    // Prose with nowhere to put it is the refusal.
    guard let directory = request.standingDirectory else {
      if request.hasStandingText {
        throw .standingCarrierUnavailable
      }
      return nil
    }
    let path = URL(filePath: directory).appending(path: name.relativePath).path
    values[.standingFile] = path
    arguments += standingArgs
    return path
  }

  /// `~` at the start means the user's home and nothing else is expanded. One
  /// implementation, shared with the image the launch re-verifies: two
  /// expansions of one spelling is how a digest ends up describing a file the
  /// spawn never sees.
  static func expandingHome(_ path: String) -> String {
    ExecutableImage.expandingHome(path)
  }
}
