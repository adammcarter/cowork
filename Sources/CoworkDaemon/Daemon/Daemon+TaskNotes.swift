import CoworkContract
import CoworkFailures
import CoworkRecords
import CoworkTransport

extension Daemon {
  /// Task notes are answered in order on the connection: each is one short
  /// read or write, and a host makes, reads and ends one task in that order.
  func answerTaskAsk(
    _ ask: SessionAsk,
    from hello: SessionHello,
    on connection: any SessionConnection,
  ) async {
    guard let request = RegistryInput.request(ask) else { return }
    let result: RegistryResult = RegistryInput.valid(ask)
      ? await TaskNoteKeeper(
        notes: taskNotes,
        records: records,
        questions: conversationService,
        wall: wall,
        failures: failures,
      ).answer(ask, for: hello.origin.session)
      : await say(DaemonRefusal.requestMalformed("invalid request"))
    try? await connection.reply(SessionAnswer(request: request, result: result))
  }
}
