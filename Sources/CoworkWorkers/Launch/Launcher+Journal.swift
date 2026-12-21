import CoworkConfig
import CoworkContract
import Foundation

extension Launcher {
  func prepareJournal(_ row: any CLIDescribing, request: LaunchRequest)
    async throws(LaunchRefusal) -> SessionJournalLaunch
  {
    guard request.conversation != nil, row.session?.driver == "cowork-session-v1" else {
      return SessionJournalLaunch(reader: nil, environment: [:], secrets: [])
    }
    guard let directory = records.recordDirectory(for: request.id) else {
      throw .choice(.session(.journalDirectoryUnavailable))
    }
    let path = directory.appending(path: "turns.jsonl").path
    let token = UUID().uuidString + UUID().uuidString
    do {
      try await files.write("", to: path, for: request.id)
      let reader = try FileTurnJournal(path: path, token: token)
      return SessionJournalLaunch(
        reader: reader,
        environment: [
          DispatchVariables.turnPath: path,
          DispatchVariables.declareToken: token,
        ],
        secrets: [token],
      )
    } catch { throw .choice(.session(.journalUnavailable)) }
  }
}
