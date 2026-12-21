import CoworkContract
import CoworkMCP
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
      return await .unreachable(rendered(TaskAnswer.unreachable(id)))
    }
    guard case let .taskNote(note) = read else {
      return await .ended(rendered(WriteResult.refusal(read)), since: Self.noNote)
    }
    switch note.progress {
    case .working: return .working(since: note.createdAt)
    case .cancelled: return .cancelled(since: note.createdAt)
    case .completed:
      do {
        guard let answer = try await TaskAnswer.answer(note, daemon: daemon) else {
          return .working(since: note.createdAt)
        }
        switch await watched(answer) {
        case let .completed(rendered): return .ended(rendered, since: note.createdAt)
        case let .cancelled(rendered): return .stopped(rendered, since: note.createdAt)
        }
      } catch {
        return await .unreachable(rendered(TaskAnswer.unreachable(id)))
      }
    }
  }

  // @use-case:tools.sdk-session.an-ended-dispatch-answers-in-mcp-shape#task-ending
  /// A watch's answer, and how its task ends: cancelled when the dispatch it
  /// reports ended cancelled, completed otherwise.
  func watched(_ result: ToolResult) async -> TaskEnding {
    let answer = await rendered(result)
    return result.fields["state"].string == DispatchState.cancelled.rawValue
      ? .cancelled(answer) : .completed(answer)
  }

  // @use-case:end tools.sdk-session.an-ended-dispatch-answers-in-mcp-shape#task-ending

  // @use-case:tools.sdk-session.a-transcript-is-announced-when-its-dispatch-ends#ended
  /// The transcripts of the dispatch a watch's answer reports, when its wait
  /// came back because the dispatch ended.
  func endedTranscripts(_ result: ToolResult) -> EndedTranscripts? {
    guard result.fields["wait"]["reason"] == "ended",
          let spelling = result.fields["id"].string,
          let id = DispatchID(spelling) else { return nil }
    return EndedTranscripts(addresses: WorkerStream.allCases
      .map { TranscriptResources.uri(id, $0) })
  }

  // @use-case:end tools.sdk-session.a-transcript-is-announced-when-its-dispatch-ends#ended

  /// A watch's answer as the task carries it, flagged as an error when its
  /// worker did not succeed.
  private func rendered(_ result: ToolResult) async -> JSON {
    await notingConfiguration(naming(
      whoIsWaiting: Self.report(Self.namingItsDispatch(result), flaggingFailure: true),
    ))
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
