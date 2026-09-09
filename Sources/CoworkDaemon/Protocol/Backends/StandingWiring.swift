import CoworkConfig
import CoworkWorkers

/// WHETHER A ROW CAN CARRY STANDING INSTRUCTIONS, said before anybody dispatches.
///
/// For an argv backend the spawn IS the disclosure, so a row that cannot carry
/// standing text has to refuse at launch — and it does. But refusing at launch
/// is necessary and not sufficient: a caller picking a backend for work that
/// depends on standing instructions finds out by dispatching, which is exactly
/// the thing the refusal exists to prevent.
///
/// The presence rule is BOTH keys. `standing_file` alone would put the pointer
/// in agent configuration cowork cannot observe, and reporting true would claim
/// a binding nobody established. `standing_args` alone is a flag with no carrier
/// behind it, pointing at a file nobody decided the location of.
///
/// The carrier rule is the launcher's own (`StandingFileTemplate`): a
/// `standing_file` the launcher would refuse as not-a-template is not wired,
/// so the listing and the launch refusal agree row for row.
///
/// The wired row is `true` with `cli.standing-unverified`, never with a bare
/// true: cowork writes the file and can never watch the agent load it.
enum StandingWiring {
  static let notWired = "cli.standing-not-wired"
  static let unverified = "cli.standing-unverified"

  static func wired(_ row: any CLIDescribing) -> Bool {
    guard let file = row.standingFile, StandingFileTemplate(file) != nil,
          let args = row.standingArgs, !args.isEmpty
    else { return false }
    return true
  }

  static func reason(_ row: any CLIDescribing) -> String {
    wired(row) ? unverified : notWired
  }
}
