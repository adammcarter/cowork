import CoworkDaemon
import CoworkMCP
import CoworkRecords
import CoworkToolKit
import Foundation

// @use-case:tools.sdk-session.a-launch-task-survives-a-restart#note
extension ToolSession {
  /// A task read from its note, through the daemon, so a task this process
  /// never saw still says what became of it. A note the daemon refuses (not
  /// known, not readable) ends the task with that refusal, never leaving a
  /// client polling a task forever.
  func watchedTask(_ id: String) async -> WatchedTask {
    guard TaskID(id) != nil else { return .none }
    let read: RegistryResult
    do {
      read = try await daemon.call(.readTask(request: UUID().uuidString, task: id))
    } catch {
      return await .unreachable(watched(TaskAnswer.unreachable))
    }
    guard case let .taskNote(note) = read else {
      return await .ended(watched(WriteResult.refusal(read)), since: Self.noNote)
    }
    switch note.progress {
    case .working: return .working(since: note.createdAt)
    case .cancelled: return .cancelled(since: note.createdAt)
    case .completed, .failed:
      do {
        guard let answer = try await TaskAnswer.answer(note, daemon: daemon) else {
          return .working(since: note.createdAt)
        }
        return await .ended(watched(answer), since: note.createdAt)
      } catch {
        return await .unreachable(watched(TaskAnswer.unreachable))
      }
    }
  }

  func watched(_ result: ToolResult) async -> JSON {
    await naming(whoIsWaiting: Self.report(Self.namingItsDispatch(result)))
  }

  // @use-case:tools.sdk-session.every-answer-names-the-id-cowork-wants#dispatch-id
  /// A task's answer with the dispatch it watched under `dispatch-id`, beside
  /// `id`, so the id cowork wants is named for what it is. A refusal, which
  /// has no fields, is left as it is.
  private static func namingItsDispatch(_ result: ToolResult) -> ToolResult {
    guard var fields = result.fields.object, let spelling = fields["id"]?.string,
          DispatchID(spelling) != nil else { return result }
    fields["dispatch-id"] = .string(spelling)
    return ToolResult(
      fields: .object(fields),
      payloadKey: result.payloadKey,
      payload: result.payload,
    )
  }

  // @use-case:end tools.sdk-session.every-answer-names-the-id-cowork-wants#dispatch-id

  /// When a task the daemon has no note of was made, for want of a note.
  private static let noNote = Date(timeIntervalSince1970: 0)
}

// @use-case:end tools.sdk-session.a-launch-task-survives-a-restart#note
