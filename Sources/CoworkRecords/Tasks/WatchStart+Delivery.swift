// @use-case:tools.sdk-session.a-reply-or-resume-runs-as-a-task#anchored-start
public extension WatchStart {
  /// Where a reply's watch starts, anchored to what was delivered and never to
  /// when its note is written: just past the question answered, or past the
  /// turn replied to. `journal` is the conversation as the delivery left it,
  /// so a question asked or a turn ended after it is never passed over.
  init(
    passingOver command: ConversationCommand,
    deliveredInto journal: ConversationJournal,
  ) {
    switch command {
    case let .answer(number, _):
      self.init(question: number, turn: journal.phase == .awaiting ? journal.turn : 0)
    case let .reply(expected, _):
      self.init(question: journal.pending?.number ?? 0, turn: expected)
    default:
      self.init()
    }
  }
}

// @use-case:end tools.sdk-session.a-reply-or-resume-runs-as-a-task#anchored-start
