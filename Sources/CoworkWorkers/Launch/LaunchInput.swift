import CoworkConfig
import CoworkContract
import Foundation

/// Framed first turn for retained stdin; the established task delivery for one-shot work.
enum LaunchInput {
  static func shape(_ request: LaunchRequest, row: any CLIDescribing)
    throws(LaunchRefusal) -> Data?
  {
    guard request.conversation == .streamJSON, row.session?.driver != "resume-per-turn" else {
      return StdinShaper().shape(request.invocation.task, as: row.taskDelivery)
    }
    if row.session?.protocolName == .acp || row.session?.driver == "acp" {
      do { return try ACPSessionDriver.initialize() } catch {
        throw .choice(.session(.acpInitialization))
      }
    }
    do { return try ConversationFrame(turn: 1, message: request.invocation.task).bytes() } catch {
      throw .unwritable(
        path: "conversation input",
        reason: "invalid first turn",
      )
    }
  }
}
