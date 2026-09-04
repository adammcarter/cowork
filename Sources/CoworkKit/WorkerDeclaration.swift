import Darwin
import Foundation

/// Why a worker stopped early, in its own words but not in prose.
///
/// A structured statement rather than a formatting convention, because a
/// convention the model must remember through a long run fails silently late —
/// in exactly the runs that most need it (ADR 026 clause 3).
///
/// **This is the WIRE shape and nothing more.** It is what JSON decodes into,
/// which means it is whatever the worker chose to write: unbounded fields,
/// somebody else's token, a statement for another dispatch. Nothing decides
/// anything from a value of this type — see `VerifiedWorkerDeclaration`.
public struct WorkerDeclaration: Equatable, Sendable, Codable {
    /// The two endings a worker may claim. Neither is ever inferred: absent a
    /// declaration a clean finish stays `succeeded` and a dirty one `failed`,
    /// and no natural-language marker is recognised (ADR 026 clause 2).
    public enum Stop: String, Equatable, Sendable, Codable {
        /// It needs a decision or a fact. Answerable by continuing the same
        /// context.
        case needsInput = "needs_input"
        /// It lacked access or a capability. Not answerable by continuing —
        /// what must change is the grant (ADR 026 clause 7).
        case blocked
    }

    public let stop: Stop
    public let reason: String
    /// Required for `needsInput`, meaningless for `blocked`. A `needs_input`
    /// with no question is a dead end wearing the name of a live one.
    public let question: String?
    /// The secret the supervisor minted for this dispatch alone.
    public let token: String
}

/// A statement that came out of the validator below, and could not have come
/// from anywhere else.
///
/// The whole of what this type is worth is that its initialiser is
/// unreachable outside this file. Round 5's first finding was that
/// `Verdict.declaring(_:)` accepted an unverified declaration value — so a
/// backend that decoded stdout-shaped JSON, or built a statement out of
/// retained bytes, could reach a terminal verdict without the channel ever
/// having been read. A documentation table cannot stop that; a type nobody
/// else can construct can.
///
/// It carries no token, deliberately. The token's whole job was to establish
/// that this statement is THIS dispatch's, and by the time one of these exists
/// that job is done — keeping the secret on the value would only carry it
/// into diagnostics and records that have no use for it.
public struct VerifiedWorkerDeclaration: Equatable, Sendable {
    public let stop: WorkerDeclaration.Stop
    /// Bounded at the channel. Validated prose flows verbatim into the verdict
    /// diagnostics a caller reads, so an uncapped field would be a worker's
    /// payload arriving by a route no output bound ever sees.
    public let reason: String
    public let question: String?

    /// `fileprivate`, which is the entire mechanism. Swift's access control is
    /// file-scoped, so this is reachable from `DeclarationChannel.read()` below
    /// and from nothing else in the module — including a future backend.
    fileprivate init(stop: WorkerDeclaration.Stop, reason: String, question: String?) {
        self.stop = stop
        self.reason = reason
        self.question = question
    }
}

/// The one door into cowork from inside a worker, held open for exactly one
/// dispatch (ADR 026 clauses 3 and 4).
///
/// Cowork is otherwise unreachable from a worker on purpose: the child
/// environment is an allow-list and no MCP server is registered for it. The
/// shape of this door is the containment:
///
///   * the worker is handed a FILE PATH and a SECRET, never a dispatch
///     identifier — there is no identity for it to edit, so there is no sibling
///     dispatch it can declare for, which matters because role fan-out makes
///     siblings routine;
///   * the record store never travels, so a worker cannot read or rewrite any
///     other dispatch's record;
///   * the secret lives in cowork's memory. The directory is `0700`, but every
///     worker on this machine runs as the same user and the temporary directory
///     is listable — so file permissions alone would not stop a sibling writing
///     here. A declaration sealed with any other secret is refused by name.
///
/// **The token is not the whole of the door, and round 5 was right about the
/// rest.** A secret decides whether a statement is believed; it decides nothing
/// about whether reading one is safe. The worker owns the file it writes, so
/// before any of the above matters the channel has to survive a path that has
/// become a symlink to something enormous, a named pipe nobody will ever write
/// to, and a perfectly valid statement carrying eighteen megabytes of prose.
public struct DeclarationChannel: Sendable, Equatable {
    public let directory: URL
    /// Minted per dispatch, held by cowork, handed only to its own worker.
    public let token: String
    /// WHERE THE WORKER'S OWN WORDS GO, and it is not always this directory.
    ///
    /// A declaration is evidence for one run and is removed with it; the
    /// journal is the dispatch's record of what its worker said and what it
    /// asked, and the parent reads it AFTER the ending. See `WorkerJournal` for
    /// the day of use that separated them.
    ///
    /// It defaults to this channel's own directory, which is the honest answer
    /// for a run with no records root: there is nowhere a later reader could
    /// look, so bytes kept anywhere else would be bytes nobody can ever read.
    public let journal: WorkerJournal

    /// Where the worker's statement lands. Inside the channel directory, so
    /// removing the channel removes the statement with it.
    public var file: URL { directory.appendingPathComponent("declaration.json") }

    /// The name `read()` opens, relative to the channel directory. It is the
    /// last component of `file` and it is spelled once: a reader that rebuilt
    /// the path from a string could be handed a different one.
    private static let leaf = "declaration.json"

    /// Where a SESSION worker declares the result of each turn. Beside
    /// `declaration.json` in the same per-dispatch directory, so removing the
    /// channel removes the turn journal with it.
    ///
    /// It cannot reuse the declaration channel and that is not a preference:
    /// `declaration.json` is one statement per DISPATCH, and a session declares
    /// a result per TURN. Appending several statements to a file whose whole
    /// contract is "one whole statement, read once the worker has gone" would
    /// make a mid-run read unable to tell a finished statement from one being
    /// replaced.
    public var turnFile: URL { directory.appendingPathComponent("turns.jsonl") }

    /// Exactly what the worker is given, and nothing else.
    public var environment: [String: String] {
        ["COWORK_DECLARE_PATH": file.path, "COWORK_DECLARE_TOKEN": token,
         // WHERE A WORKER SPEAKS WITHOUT STOPPING — see `WorkerMessages`. It is
         // handed to every worker rather than only to a session's, because
         // saying something is not a turn: a one-shot worker has as much reason
         // to report a finding as an interactive one, and the journal is
         // created with the directory either way.
         //
         // Sealed with the SAME token as the declaration. One secret, one trust
         // question, one thing to leak.
         "COWORK_MESSAGE_PATH": journal.messageFile.path,
         // AND THE TWO HALVES OF STOPPING TO ASK — see `WorkerJournal`. They
         // are separate variables rather than one directory the worker walks,
         // on the rule this set already keeps: a worker is handed the exact
         // paths it may use, never a place to look around in.
         //
         // Both are given to every worker for the reason the message path is:
         // needing a decision is not a turn, and a one-shot worker is the one
         // most likely to hit a fork nobody anticipated. A QUESTION is sealed
         // with the same token the declaration and the messages are, because
         // cowork has to know the question is this dispatch's worker speaking.
         //
         // AN ANSWER IS NOT SEALED, and that is a decision rather than an
         // omission. The seal would have to be the token written into a file
         // under the records root, and for an attached run the token is today
         // on disk nowhere at all. What it would buy is nothing: `DispatchRecord`
         // says in as many words that the token "is NOT a defence against a
         // hostile sibling — every worker here runs as the same user, so a token
         // in a file is a bearer token any of them can read", and a sibling that
         // can write into this `0700` directory can read the victim's
         // environment for the secret by the same authority. So the answer is
         // trusted for the reason every other path here is: cowork wrote it,
         // into a directory named after one dispatch, and a worker that cannot
         // trust the directory it was handed cannot trust its own task either.
         "COWORK_ASK_PATH": journal.questionFile.path,
         "COWORK_ANSWER_PATH": journal.answerFile.path]
    }

    /// The same, plus the turn channel — and ONLY for an interactive dispatch.
    ///
    /// The conditional is the whole of why this is a second property rather
    /// than a widened first one. `TheChildIsBornCleanJourney` pins the child
    /// environment to an exact list, and its comment says exactly why:
    /// *"nothing leaked" is satisfied by a build that quietly ADDS something
    /// nobody reviewed.* That test is right. A one-shot worker's set stays
    /// exactly what it was, and a conditional, declared, tested addition is not
    /// the quiet one that test exists to catch.
    public var sessionEnvironment: [String: String] {
        environment.merging(["COWORK_TURN_PATH": turnFile.path]) { _, new in new }
    }

    /// What cowork found in the channel when the dispatch ended.
    ///
    /// `Sendable` because it is read inside the guardian's actor and decided on
    /// inside the registry's. A result that could not cross that boundary would
    /// have to be re-read by whoever settles the record, and a second read is a
    /// second answer — taken after the run, from a door the dispatcher may
    /// already have shut behind it.
    public enum Read: Equatable, Sendable {
        case none
        case declared(VerifiedWorkerDeclaration)
        /// A statement cowork cannot attribute or cannot use. A third case
        /// rather than a silent `none`, because dropping it would hide either a
        /// corrupt write or an attempt to speak for someone else — and would
        /// report a broken channel as a worker that simply did not use one
        /// (ADR 026 clause 9).
        case refused(String)
    }

    // MARK: The bounds a statement is read under

    /// The most a whole statement may be, in bytes.
    ///
    /// Checked against the opened file's own size BEFORE a byte is read, and
    /// then again against what the read actually produced, because a worker can
    /// grow a file between the two. Generous enough that no honest statement
    /// meets it and small enough that meeting it costs nothing: the memory a
    /// worker can make cowork spend is the whole point of the bound.
    static let maximumBytes = 1 << 20

    /// The most any one field may be, in bytes.
    ///
    /// Separate from the file bound and much smaller, because they answer
    /// different questions. The file bound is about what cowork will READ; this
    /// is about what cowork will CARRY — validated `reason` and `question` flow
    /// verbatim into the verdict diagnostics, into the record, and out through
    /// every reader of it. A field under the file bound and past this one is a
    /// statement nobody needed to make that long.
    static let maximumFieldBytes = 4096

    public init(directory: URL, token: String, journal: WorkerJournal? = nil) {
        self.directory = directory
        self.token = token
        self.journal = journal ?? WorkerJournal(directory: directory)
    }

    /// One channel, for one dispatch, or none at all.
    ///
    /// `nil` when the directory cannot be made: the dispatch then runs with no
    /// declaration surface, which is visible rather than fatal — the variables
    /// are simply absent, and a worker that looks for them finds nothing rather
    /// than being handed a door that leads somewhere else (ADR 026 clause 6).
    /// One channel, for one dispatch, in a place that OUTLIVES this process.
    ///
    /// **Not a nicety — a detached run is unreadable without it.** The ordinary
    /// channel lives in the system temporary directory under a name carrying
    /// this cowork's pid, which is exactly right while the process holding the
    /// run is the process that reads the statement. A detached worker's
    /// statement is read by a LATER cowork, and a later cowork can neither guess
    /// that name nor tell the directory apart from any other dead server's
    /// litter. So a detached dispatch's channel goes beside its transcript,
    /// under the records store, where the adopter is already looking.
    ///
    /// `nil` on the same terms as `made()`: a dispatch with no declaration
    /// surface runs without one rather than not at all.
    public static func made(under home: URL, journal: WorkerJournal? = nil)
        -> DeclarationChannel?
    {
        let directory = home.appendingPathComponent("declare")
        guard (try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])) != nil else { return nil }
        return prepared(directory: directory, journal: journal)
    }

    public static func made(journal: WorkerJournal? = nil) -> DeclarationChannel? {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("cowork-declare-\(getpid())-\(UUID().uuidString)")
        guard (try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])) != nil else { return nil }
        // Enough that guessing is not a strategy. The mode keeps other accounts
        // out; this keeps a sibling of this user's own out.
        return prepared(directory: directory, journal: journal)
    }

    /// The channel both factories hand back, with its journal's directory made
    /// before a worker is told the path to it.
    ///
    /// A journal directory that cannot be made is NOT a refusal. The whole
    /// channel would then be `nil` and the dispatch would run with no
    /// declaration surface at all — losing the statement that decides its
    /// verdict, over a directory whose only job is to carry chatter. The worker
    /// is told the path either way and finds out by being refused, which is the
    /// same shape every other write here has.
    private static func prepared(directory: URL,
                                 journal: WorkerJournal?) -> DeclarationChannel {
        let channel = DeclarationChannel(directory: directory, token: UUID().uuidString,
                                         journal: journal)
        try? channel.journal.make()
        return channel
    }

    /// Remove the channel and the statement inside it. A declaration is
    /// evidence for exactly one run, and a leftover file is a statement waiting
    /// to be read as some later dispatch's.
    public func remove() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// What the worker put in the channel, read under a bound or not at all.
    ///
    /// The order is the substance. Every check below happens before the one
    /// after it can cost anything: the file is opened without following a link,
    /// its TYPE is established from the descriptor cowork is already holding,
    /// its SIZE is read off that same descriptor, and only then does a byte
    /// move. The old shape — `fileExists` and then an unbounded
    /// `Data(contentsOf:)` — did all of its deciding after the memory had been
    /// spent, and followed whatever the path led to on the way.
    public func read() -> Read {
        guard let bytes = bounded() else { return .refused("declare.unreadable") }
        switch bytes {
        case .absent:
            // Most runs. Clause 2: absent a declaration the exit code decides,
            // and nothing about that is a fault.
            return .none
        case let .refused(why):
            return .refused(why)
        case let .read(data):
            return validated(data)
        }
    }

    /// What one bounded look at the channel found.
    private enum Ingestion {
        case absent
        case read(Data)
        case refused(String)
    }

    /// The statement's bytes, or the reason there are none to have.
    ///
    /// `nil` only for a channel directory cowork itself cannot open, which is
    /// its own fault rather than anything the worker did.
    private func bounded() -> Ingestion? {
        // The DIRECTORY first, and without following a link either. Everything
        // after this is relative to a descriptor cowork opened itself, so no
        // component of the path can be swapped between the check and the use —
        // which is the whole of what an absolute path re-resolved twice cannot
        // promise.
        let channel = directory.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return Darwin.open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard channel >= 0 else { return nil }
        defer { Darwin.close(channel) }

        // `O_NOFOLLOW` refuses a final component that is a symlink, and
        // `O_NONBLOCK` is what stops a named pipe with no writer holding the
        // supervisor for ever — the worker has gone, so nothing is ever going
        // to open the other end.
        let statement = Darwin.openat(channel, Self.leaf,
                                      O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard statement >= 0 else {
            switch errno {
            case ENOENT:
                return .absent
            case ELOOP, EMLINK:
                // A link, refused BY NAME. `declare.malformed` would say cowork
                // opened it and did not like what was inside, which is a
                // different and much worse claim: it sends whoever reads it
                // looking for a broken statement that was never read.
                return .refused("declare.not-a-regular-file")
            default:
                return .refused("declare.unreadable")
            }
        }
        defer { Darwin.close(statement) }

        var facts = stat()
        guard fstat(statement, &facts) == 0 else { return .refused("declare.unreadable") }
        // A regular file, owned by this user, with exactly one name. A pipe, a
        // device and a directory are each refused as what they are; a second
        // hard link means the same bytes are reachable by a name cowork was
        // never given.
        guard facts.st_mode & S_IFMT == S_IFREG, facts.st_uid == geteuid(),
              facts.st_nlink == 1 else {
            return .refused("declare.not-a-regular-file")
        }
        // The size is refused AS A SIZE, before a byte is read. Reading four
        // megabytes and then rejecting it is the failure: the memory is spent
        // by the time anything has an opinion, and a worker can spend it again
        // whenever it likes.
        guard facts.st_size <= Self.maximumBytes else {
            return .refused("declare.too-large")
        }

        return readingBounded(statement)
    }

    /// Every byte of a statement already known to be small enough, and one more
    /// than that if the file grew while it was being read.
    private func readingBounded(_ descriptor: Int32) -> Ingestion {
        // One past the bound, so a file that grew between the size check and
        // the read is caught by the read rather than trusted because of the
        // check. The check is what makes this allocation safe; the extra byte
        // is what makes it honest.
        var bytes = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while bytes.count <= Self.maximumBytes {
            let taken = buffer.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress, $0.count)
            }
            if taken < 0 {
                if errno == EINTR { continue }
                // `EAGAIN` on a descriptor opened non-blocking is a channel
                // that had nothing to give and is not a regular file after all;
                // everything else is the descriptor failing.
                return .refused(errno == EAGAIN ? "declare.not-a-regular-file"
                                                : "declare.unreadable")
            }
            if taken == 0 { return .read(bytes) }
            bytes.append(contentsOf: buffer[0..<taken])
        }
        return .refused("declare.too-large")
    }

    /// The statement these bytes describe, if cowork may act on it.
    ///
    /// Nothing here can be reached with a value the caller supplied: the only
    /// way to a `VerifiedWorkerDeclaration` is through this function, and the
    /// only way to this function is through a bounded read of this dispatch's
    /// own channel.
    private func validated(_ bytes: Data) -> Read {
        guard let declared = try? JSONDecoder().decode(WorkerDeclaration.self, from: bytes) else {
            // Never `.none`. Degrading here would report a broken channel as a
            // worker that simply did not use it — and the run whose channel
            // broke is exactly the run that needed it (clause 9).
            return .refused("declare.malformed")
        }
        // Compared before anything in the statement is believed. Every worker
        // on this machine runs as the same user and the temporary directory is
        // listable, so the directory mode does not keep a SIBLING out; the
        // secret is what makes this channel one dispatch wide.
        guard declared.token == token else {
            return .refused("declare.wrong-token")
        }
        // Under the file bound and still absurd. This is where the eighteen
        // megabytes stopped being a size problem and became an availability
        // one: a valid statement's prose used to flow verbatim into
        // `record.json`, and the record then exceeded the limit a projection
        // will read — so a worker could make its own dispatch permanently
        // unlistable through the one door it was legitimately handed.
        let fields = [declared.reason] + (declared.question.map { [$0] } ?? [])
        guard fields.allSatisfy({ $0.utf8.count <= Self.maximumFieldBytes }) else {
            return .refused("declare.field-too-large")
        }
        guard !declared.reason.isEmpty else {
            return .refused("declare.missing-reason")
        }
        // A needs_input with nothing to answer is a dead end wearing the name of
        // a live one (clause 7).
        if declared.stop == .needsInput,
           declared.question?.isEmpty ?? true {
            return .refused("declare.question-required")
        }
        return .declared(VerifiedWorkerDeclaration(stop: declared.stop, reason: declared.reason,
                                                   question: declared.question))
    }
}
