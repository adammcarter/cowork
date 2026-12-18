/// A failure that can say what it is in a fixed word.
///
/// The word is the one thing that may leave the process that caught the
/// failure: a client, the daemon socket and a log line all carry it. What
/// happened, in any words, is the detail, and that goes to a process's own
/// stderr and the command line only.
///
/// All three are requirements, not only extension members, because every edge
/// holds the failure as `any FailureNaming` and a member that lives only in an
/// extension is not reached through the existential.
public protocol FailureNaming: Error, Sendable {
  /// The fixed word. The one thing an adopter must write.
  var word: FailureWord { get }
  /// The id of the dispatch or task this failure is about, when it is about one.
  var subject: String? { get }
  /// What happened, in any words. For stderr and the command line only.
  var detail: String? { get }
}

public extension FailureNaming {
  var subject: String? {
    nil
  }

  var detail: String? {
    nil
  }

  /// The same failure, about `id` when it names no dispatch or task itself.
  func about(_ id: String) -> any FailureNaming {
    subject == nil ? FailureAbout(self, subject: id) : self
  }

  /// What crosses: the word and the subject, and nothing that can hold text.
  var said: SaidFailure {
    SaidFailure(word: word, id: subject)
  }
}
