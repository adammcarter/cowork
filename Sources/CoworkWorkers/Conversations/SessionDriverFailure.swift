/// Fixed diagnostics contain neither protocol payloads nor dispatch secrets.
package enum SessionDriverFailure: String, Error {
  case journalUnavailable = "session.journal_unavailable"
  case journalOversized = "session.journal_oversized"
  case frameOversized = "session.frame_oversized"
  case invalidFrame = "session.invalid_frame"
  case incompatibleVersion = "session.acp_version"
  case invalidSession = "session.acp_session"
  case remoteError = "session.acp_error"
  case inputUnavailable = "session.input_unavailable"
}
