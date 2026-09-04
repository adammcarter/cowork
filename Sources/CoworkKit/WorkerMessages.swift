import Darwin
import Foundation

/// One thing a worker said while it was still working.
///
/// **A journal, not a statement, and the difference is the whole design.**
/// `declaration.json` beside this is one statement per dispatch: written once,
/// read after the worker has gone, and deliberately unable to be replaced —
/// because a statement a reader cannot be sure it has all of is a statement it
/// cannot act on. A worker that is still working needs the opposite. Many
/// lines, appended as it goes, readable while it runs.
///
/// So this is `messages.jsonl`, exactly as `turns.jsonl` is a journal for the
/// same reason. It used to live in the declaration's own directory so that a
/// detached run's messages travelled with its statement; one day of use showed
/// that the directory is removed the moment the run settles, which is exactly
/// when the parent goes looking. It lives in `WorkerJournal` now — under the
/// records store, keyed by the dispatch, outliving the run — and that document
/// carries the whole argument.
public struct WorkerMessage: Equatable, Sendable, Codable {
    /// How loud this is, and nothing more.
    ///
    /// **Severity only, because the ACTION is carried by which tool was
    /// called.** A worker that needs an answer calls the tool that waits for
    /// one; a worker that is reporting calls the tool that returns at once. So
    /// there is no level here meaning "and please do something", and none is
    /// wanted: a reader learns whether it must act from the shape of the call,
    /// never by reading prose to find out.
    ///
    /// Three words rather than the usual five. `debug` is absent because either
    /// the parent reads it, in which case it is `info`, or nobody does, in
    /// which case it is a file that grows. `other` is absent because a bucket
    /// with no meaning collects everything the moment the vocabulary is
    /// slightly wrong, and then no message in the journal is actionable. A
    /// fourth word should be added deliberately, by someone who can say what a
    /// reader does differently on seeing it.
    public enum Level: String, Equatable, Sendable, Codable, CaseIterable {
        /// Progress, findings, decisions taken. Nothing is being asked.
        case info
        /// Something looks wrong and the worker is carrying on anyway.
        case warn
        /// Something IS wrong. The worker may still be carrying on — an ending
        /// is a `finish`, never a message.
        case error
    }

    public let level: Level
    /// The worker's own words, bounded at `maximumFieldBytes` on the way in.
    public let text: String
    /// WHOSE WORDS THESE ARE — the dispatch's channel token, stamped by the
    /// journal on the way in and checked by the journal on the way out.
    ///
    /// Optional because a journal with no seal writes none and a line written
    /// before this existed carries none. A reader that HAS a seal takes exactly
    /// its own token and nothing else: absent is not a pass, or a forgery would
    /// only have to leave the field out.
    public let token: String?

    public init(level: Level, text: String, token: String? = nil) {
        self.level = level
        self.text = text
        self.token = token
    }

    /// The same message, under this dispatch's seal.
    ///
    /// The JOURNAL stamps it and no caller does. A token supplied by whoever
    /// built the message would be a token a caller could forget, and forgetting
    /// it silently is exactly what the read check must be able to catch.
    func sealed(with token: String?) -> WorkerMessage {
        WorkerMessage(level: level, text: text, token: token)
    }
}

public extension DeclarationChannel {
    /// Where a worker appends what it has to say — `COWORK_MESSAGE_PATH`.
    ///
    /// The JOURNAL'S path and no longer this directory's. See `WorkerJournal`
    /// for the day of use that separated them: a declaration is evidence for
    /// one run and is removed with it, and the parent reads the messages after
    /// the ending.
    var messageFile: URL { journal.messageFile }

    /// The most a worker may say in one dispatch.
    ///
    /// A bound rather than a courtesy: the journal is read into memory by
    /// anything that reports on the dispatch, and a model that narrates every
    /// thought would otherwise decide how much a reader spends. Generous enough
    /// that no worker with something to say meets it.
    static var maximumMessages: Int { 256 }

    /// The most a worker may STOP to ask in one dispatch.
    ///
    /// Far smaller than the message bound, and the gap is the point. A message
    /// costs a reader a line; a question costs a person a decision and stops
    /// the work until they make it, so a worker that has asked thirty-two
    /// questions is not a worker being careful — it is a worker that was given
    /// a task it cannot do, and the honest end to that is a `blocked`
    /// declaration rather than a thirty-third question.
    static var maximumQuestions: Int { 32 }

    /// Why a message was not written. Typed, because every one of these is a
    /// different thing for a worker to do about it: shorten it, stop talking,
    /// or find out why it is speaking for somebody else.
    enum Refused: Error, Equatable, Sendable, CustomStringConvertible {
        /// The token is not this dispatch's.
        case notOurs
        /// Past `maximumFieldBytes`.
        case tooLong(Int)
        /// Past `maximumMessages`.
        case tooMany
        /// Cowork could not write. Its own fault, never the worker's.
        case unwritable(String)

        public var description: String {
            switch self {
            case .notOurs:
                "message.not_ours: that token is not this dispatch's"
            case let .tooLong(bytes):
                "message.too_long: \(bytes) bytes, and a message may be "
                    + "\(DeclarationChannel.maximumFieldBytes) at most"
            case .tooMany:
                "message.too_many: this dispatch has already said "
                    + "\(DeclarationChannel.maximumMessages) things"
            case let .unwritable(why):
                "message.unwritable: \(why)"
            }
        }
    }

    /// Append one message, or refuse it and write nothing.
    ///
    /// **Every check happens before a byte moves**, on the rule the declaration
    /// channel keeps: a refusal that still appended would put a stranger's
    /// words, or an unbounded field, into this dispatch's record — and the
    /// caller would have been told it failed.
    ///
    /// The token is checked in constant time for the same reason the
    /// declaration's is, and against the same secret: a second token would be a
    /// second thing to leak and a second thing to get wrong, for one trust
    /// question that is already answered.
    ///
    /// **What the WRITE-door check is and is not**, said plainly because it was
    /// once mistaken for the whole containment. At the only real call site the
    /// child server passes `channel.token`, so the comparison is a value against
    /// itself — exactly as it is at `declare`'s door, and for the same reason:
    /// this process holds one channel, built from one environment, and there is
    /// no other token it could offer. The door is worth having because it is the
    /// door a KIT caller comes through, and the suite proves it by offering a
    /// stranger's secret. What makes the check mean something in the product is
    /// the other end: the token goes into the line, and the parent reads it back
    /// against the one its own record names.
    func send(_ message: WorkerMessage, token offered: String) throws(Refused) {
        guard constantTimeEqual(offered, token) else { throw .notOurs }
        try journal.append(message)
    }

    /// Everything the worker has said so far, in the order it said it.
    func messages() -> [WorkerMessage] { journal.messages() }

    /// Ask, and be given the number the answer will name.
    ///
    /// The token is checked the same way `send` checks it and against the same
    /// secret, because it answers the same question: is this dispatch's own
    /// worker speaking — and, as there, the answer that reaches the parent is
    /// the token written INTO the question rather than this comparison. What
    /// differs is only what a refusal COSTS: a message refused is a line nobody
    /// reads, and a question refused is a worker that must decide for itself or
    /// stop.
    func ask(_ question: String, token offered: String) throws(Refused) -> WorkerQuestion {
        guard constantTimeEqual(offered, token) else { throw .notOurs }
        return try journal.ask(question)
    }

    /// Equal, in time that does not depend on where they differ.
    private func constantTimeEqual(_ offered: String, _ known: String) -> Bool {
        let a = Array(offered.utf8), b = Array(known.utf8)
        guard a.count == b.count else { return false }
        var difference: UInt8 = 0
        for (left, right) in zip(a, b) { difference |= left ^ right }
        return difference == 0
    }
}
