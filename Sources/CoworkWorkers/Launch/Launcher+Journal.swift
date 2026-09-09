import CoworkConfig
import Foundation

extension Launcher {
  func prepareJournal(_ row: any CLIDescribing, request: LaunchRequest)
    async throws(LaunchRefusal) -> SessionJournalLaunch
  {
    guard request.conversation != nil, row.session?.driver == "cowork-session-v1" else {
      return SessionJournalLaunch(reader: nil, environment: [:], secrets: [])
    }
    guard let directory = records.recordDirectory(for: request.id) else {
      throw .invalidChoice("session.journal_directory_unavailable")
    }
    let path = directory.appending(path: "turns.jsonl").path
    let token = UUID().uuidString + UUID().uuidString
    do {
      try await files.write("", to: path, for: request.id)
      let reader = try FileTurnJournal(path: path, token: token)
      return SessionJournalLaunch(
        reader: reader,
        environment: [
          "COWORK_TURN_PATH": path,
          "COWORK_DECLARE_TOKEN": token,
        ],
        secrets: [token],
      )
    } catch { throw .invalidChoice("session.journal_unavailable") }
  }
}
