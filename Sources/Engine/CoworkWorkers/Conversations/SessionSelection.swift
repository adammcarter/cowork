import CoworkConfig

/// Validates only loaded format identifiers, never a concrete backend name.
enum SessionSelection {
  static func validate(_ row: any CLIDescribing) throws(LaunchRefusal) {
    guard let session = row.session else { throw .invalidChoice("interactive.no_driver") }
    if session.driver == "cowork-session-v1" {
      throw .invalidChoice("interactive.unsupported_driver: cowork-session-v1")
    }
    if let driver = session.driver,
       !["resume-per-turn", "retained-stdin"].contains(driver)
    {
      throw .invalidChoice("interactive.unknown_driver: \(driver)")
    }
    if session.driver == "resume-per-turn" {
      guard session.resumeArgs != nil || row.resumeArgs != nil,
            let field = row.continuationField, !field.isEmpty
      else {
        throw .invalidChoice("interactive.resume_unavailable")
      }
    }
  }
}
