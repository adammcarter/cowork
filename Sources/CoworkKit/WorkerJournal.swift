import Darwin
import Foundation

/// A journal entry that says which dispatch wrote it.
///
/// Two types conform and the third deliberately does not: a message and a
/// question are the WORKER's writes and must be attributable, and an answer is
/// cowork's own write into a directory it named after one dispatch.
protocol SealedByItsDispatch {
    /// The channel token this entry was written under, or `nil` for one written
    /// by a journal that had no seal to stamp.
    var token: String? { get }
}

extension WorkerMessage: SealedByItsDispatch {}
extension WorkerQuestion: SealedByItsDispatch {}

/// EVERYTHING A WORKER AND ITS PARENT SAY TO EACH OTHER WHILE THE WORK IS
/// STILL GOING ON, in one directory that outlives the run.
///
/// Three journals, and the split is the same one the child's three tools make:
///
/// ```
///   messages.jsonl    the worker speaks and carries on          tell_parent
///   questions.jsonl   the worker stops and waits for an answer  ask_parent
///   answers.jsonl     COWORK writes; the worker reads and goes on
/// ```
///
/// **Why this is not the declaration directory, one day after it was.**
/// `messages.jsonl` was put beside `declaration.json` because a detached run's
/// messages should travel with its statement rather than sit in a temporary
/// directory named after a pid that has gone. The reasoning was right and the
/// directory was wrong: `Dispatcher.swift` removes the declaration channel the
/// moment the run settles — it must, because a statement left behind is one a
/// later dispatch could read as its own — and the ordinary shape of a dispatch
/// is `dispatch → wait → the worker ends → status`. So every `tell_parent` a
/// worker made was deleted at exactly the moment its parent went looking for
/// it. A message nobody can see is worse than no message, because the worker
/// believes it has communicated.
///
/// A declaration is evidence for ONE RUN and goes with it. A journal is the
/// dispatch's own record of what its worker said, and it outlives the run for
/// the same reason the transcript does.
///
/// **One spelling, `<records root>/<id>/worker`**, given by `of(_:under:)` and
/// nowhere else. A per-turn session channel is fresh every turn and a detached
/// channel lives under `detached/`, so the declaration directory has two
/// spellings already; the journal has one, and every writer and every reader
/// gets it from the same function. A writer naming one path while a reader
/// looked for a slightly different one is a journal nobody can find.
///
/// **A run with no records root keeps its journal inside its own channel** and
/// loses it with the run, which is honest: there is no root for a later reader
/// to look under, so bytes kept anywhere else would be bytes nobody can ever
/// read.
///
/// **How long it lives, and what it can cost, said out loud.** Nothing deletes
/// `<root>/<id>` wholesale — retention reclaims output GENERATIONS and the
/// record stays (`dispatch.purge.a_transcript_past_its_age_is_deleted_and_its_record_stays`)
/// — so a journal lives exactly as long as the record it belongs to, which is
/// the right answer: it is part of what happened, like the transcript. Its
/// worst case is the product of the bounds below and nothing else: 256 messages
/// and 32 questions of 4 KiB, and 32 answers at the bound a caller's message to
/// a worker already has. No new number was chosen for any of them.
///
/// **AND WHAT MAKES THE WORDS IN IT THIS DISPATCH'S OWN.** The directory is
/// `<root>/<id>/worker`, which is guessable for every dispatch on the machine,
/// where a declaration directory is a UUID. So the path cannot be the answer to
/// "whose words are these", and until 2026-09-04 nothing else was either:
/// `send` and `ask` compared `channel.token` against `channel.token`, and the
/// records they wrote carried no token for a reader to check. Measured: a plain
/// shell that was not the dispatch's worker, holding a token cowork never
/// minted, wrote a message and a question into another dispatch's journal — the
/// victim's parent reported both as its own worker's, and its `dispatch_wait`
/// short-circuited for ever on a question nobody had asked.
///
/// The rule is now the declaration channel's, which always had it right: a
/// token goes INTO each record on the way in, and is checked on the way out.
/// `seal` is that token. A journal that has one takes only entries carrying
/// exactly it; a journal that has none cannot check and takes what it finds.
///
/// **What the seal is worth, exactly.** The same as
/// `DispatchRecord.declarationToken` says of itself, and no more: it tells this
/// dispatch's words from a leftover journal, a worker that wrote to the wrong
/// path, or a process pointed at a guessed directory. It is NOT a defence
/// against a hostile sibling — every worker here runs as the same user, and the
/// token is in the record that names this journal (ADR 002). It is the
/// difference between a dispatch's record being its own worker's words and
/// being anybody's, which is the thing that was missing.
public struct WorkerJournal: Sendable, Equatable {
    public let directory: URL
    /// The dispatch's channel token: stamped into every message and question
    /// written here, and required of every one read back.
    ///
    /// `nil` for a reader that has no token to check with — a record written
    /// before the token was stored, or a run that never got a channel. Those
    /// journals stay exactly as forgeable as they were, which is the honest
    /// answer: refusing everything would silence real workers over a secret
    /// that was never minted.
    public let seal: String?

    public init(directory: URL, seal: String? = nil) {
        self.directory = directory
        self.seal = seal
    }

    /// The same journal, read and written under this dispatch's token.
    public func sealed(with seal: String?) -> WorkerJournal {
        WorkerJournal(directory: directory, seal: seal)
    }

    /// The one place a dispatch's journal lives, for the writer and the reader
    /// alike.
    ///
    /// `sealedWith` is the dispatch's channel token where the caller has it —
    /// from the record for a parent, from the environment for the child. A
    /// caller that passes nothing gets a journal that cannot tell one writer
    /// from another, so it is spelled at every call site rather than defaulted
    /// quietly.
    public static func of(_ id: DispatchID, under root: URL,
                          sealedWith seal: String? = nil) -> WorkerJournal {
        WorkerJournal(directory: root.appendingPathComponent(id.value)
            .appendingPathComponent("worker"), seal: seal)
    }

    /// Where a worker appends what it has to say — `COWORK_MESSAGE_PATH`.
    public var messageFile: URL { directory.appendingPathComponent("messages.jsonl") }
    /// Where a worker appends a question it is WAITING on — `COWORK_ASK_PATH`.
    public var questionFile: URL { directory.appendingPathComponent("questions.jsonl") }
    /// Where COWORK writes the answers, and the worker reads them —
    /// `COWORK_ANSWER_PATH`.
    ///
    /// **An answer is NOT token-sealed, where a message and a question now are**,
    /// and the asymmetry is a decision rather than an omission. The two above are
    /// sealed because they are the WORKER's writes and cowork has to establish
    /// that this dispatch's own worker is speaking. An answer is cowork writing
    /// into a directory it named after one dispatch, and the worker reading it
    /// trusts that directory for the same reason it trusts its own task.
    ///
    /// Sealing it would need a secret the WORKER could check against, which it
    /// has: it holds the same token. What stops that being worth doing is the
    /// same thing that bounds what the seal above is worth —
    /// `DispatchRecord.declarationToken` says the token "is NOT a defence
    /// against a hostile sibling — every worker here runs as the same user", and
    /// a sibling that can write into this `0700` directory can read the victim's
    /// environment for the secret by the same authority. Worth revisiting the
    /// day the threat model in ADR 002 changes, and not before.
    public var answerFile: URL { directory.appendingPathComponent("answers.jsonl") }

    /// Make the directory, `0700`, exactly as the declaration channel's is.
    ///
    /// Every worker on this machine runs as the same user and the records root
    /// is listable, so the mode keeps other ACCOUNTS out and nothing more.
    /// Nothing here keeps a sibling of this user's own from WRITING — the path
    /// is `<root>/<id>/worker` and it is guessable. What the seal on each entry
    /// does is stop those bytes being read back as this dispatch's worker's
    /// words, which is a containment on belief rather than on access, and is
    /// what ADR 002's threat model actually admits of.
    public func make() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    // MARK: What is in it

    public func messages() -> [WorkerMessage] {
        thisDispatchs(read(messageFile, ceiling: DeclarationChannel.maximumMessages
            * DeclarationChannel.maximumFieldBytes * 2))
    }

    public func questions() -> [WorkerQuestion] {
        thisDispatchs(read(questionFile, ceiling: DeclarationChannel.maximumQuestions
            * DeclarationChannel.maximumFieldBytes * 2))
    }

    /// COWORK'S OWN WRITES, and the one journal here that is not sealed. See
    /// `answerFile` for why that is a decision rather than an omission.
    public func answers() -> [WorkerAnswer] {
        read(answerFile, ceiling: DeclarationChannel.maximumQuestions
            * SessionBound.messageBytes * 2)
    }

    /// Only what this dispatch's own worker wrote, where that can be told.
    ///
    /// **A refused entry is dropped silently, and that is this journal's
    /// existing posture rather than a new one**: a damaged line is skipped for
    /// the same reason, because these are bytes a worker wrote. No count of
    /// what was dropped is rendered — an honest run never has one, and a field
    /// on every reply for a case that cannot happen honestly is paid for by
    /// every reader of every record.
    private func thisDispatchs<Entry: SealedByItsDispatch>(_ entries: [Entry]) -> [Entry] {
        guard let seal else { return entries }
        return entries.filter { $0.token == seal }
    }

    /// The question this worker is STOPPED ON, or `nil` when it is not stopped.
    ///
    /// The LAST question with no answer, rather than the first. A worker asks
    /// one question at a time — `ask_parent` does not return until it is
    /// answered — so there is at most one, and taking the last is what makes an
    /// answer that arrived out of order settle the right one rather than leave
    /// the worker waiting on a question cowork thinks it has dealt with.
    public var pending: WorkerQuestion? {
        let answered = Set(answers().map(\.number))
        return questions().last { !answered.contains($0.number) }
    }

    /// The answer to one question, or `nil` while nobody has given one.
    public func answer(to number: Int) -> WorkerAnswer? {
        answers().last { $0.number == number }
    }

    // MARK: What goes into it

    /// One message, appended or refused, and nothing in between.
    ///
    /// Every check happens before a byte moves, on the rule the declaration
    /// channel keeps: a refusal that still appended would put an unbounded
    /// field into this dispatch's record and tell the caller it had failed.
    public func append(_ message: WorkerMessage) throws(DeclarationChannel.Refused) {
        try bounded(message.text, at: DeclarationChannel.maximumFieldBytes)
        // This dispatch's OWN count, because `messages()` now answers only for
        // this dispatch. A worker's bound is not spent by somebody else's
        // writing into the file.
        guard messages().count < DeclarationChannel.maximumMessages else {
            throw .tooMany
        }
        try write(message.sealed(with: seal), to: messageFile)
    }

    /// One question, numbered by what is already in the journal.
    ///
    /// **Cowork numbers it, never the worker.** A number the caller supplied
    /// would be a number a worker could repeat, and an answer would then settle
    /// whichever of the two the reader happened to find — so the one thing that
    /// tells two questions apart would be the worker's to get wrong.
    public func ask(_ text: String) throws(DeclarationChannel.Refused) -> WorkerQuestion {
        try bounded(text, at: DeclarationChannel.maximumFieldBytes)
        let asked = questions()
        guard asked.count < DeclarationChannel.maximumQuestions else {
            throw .tooMany
        }
        // NUMBERED WITHIN THIS DISPATCH'S OWN QUESTIONS, which is what
        // `questions()` now answers. A number taken from a file somebody else
        // had also written into would be a number this worker's answer could
        // never be matched against.
        let question = WorkerQuestion(number: (asked.last?.number ?? 0) + 1, text: text,
                                      token: seal)
        try write(question, to: questionFile)
        return question
    }

    /// What the parent said back, written where the worker is watching.
    ///
    /// Bounded at `SessionBound.messageBytes`, which is the bound a caller's
    /// message to a worker already has. It is the same kind of thing — a
    /// caller's words handed to a worker — and a second number for one question
    /// is a second number to get wrong.
    ///
    /// **It refuses in the PARENT'S vocabulary and not the child's**, which it
    /// did not until 2026-09-04. It threw `DeclarationChannel.Refused.tooLong`,
    /// whose words are `message.too_long: … a message may be 4096 at most` —
    /// the refusal a WORKER gets for an oversized `tell_parent`, arriving at
    /// `dispatch_reply`, naming a bound 256 times smaller than the one being
    /// enforced. Measured: a 2 MiB answer was refused with that sentence and
    /// 5,000 bytes were accepted in the same run, so the number a caller would
    /// have acted on was contradicted by its own next call.
    public func answer(_ text: String, to number: Int) throws(QuestionRefusal) {
        let bytes = text.utf8.count
        guard bytes <= SessionBound.messageBytes else {
            throw .tooLong(bytes: bytes, limit: SessionBound.messageBytes)
        }
        do {
            try write(WorkerAnswer(number: number, text: text), to: answerFile)
        } catch {
            // Cowork's own failure to write, in the caller-facing case that says
            // so. The bound above is the one thing here that IS the caller's
            // fault, and it has its own case for exactly that reason.
            throw .couldNotBeWritten("\(error)")
        }
    }

    // MARK: The mechanics, in one place because the three journals share them

    private func bounded(_ text: String,
                         at limit: Int) throws(DeclarationChannel.Refused) {
        let bytes = text.utf8.count
        guard bytes <= limit else { throw .tooLong(bytes) }
    }

    /// Append one line, or refuse and write nothing.
    ///
    /// `O_APPEND`, so two writers racing cannot interleave a line: the offset
    /// move and the write are one operation to the kernel, which is the only
    /// reason a journal with more than one writer is safe at all.
    ///
    /// **The write door and the read door ask the same three questions**, and
    /// until 2026-09-04 they did not. This one followed a link and the reader
    /// refused one, which is worse than either door being wrong on its own:
    /// measured against the shipped binary, `messages.jsonl` replaced by a
    /// symlink had cowork's own child server appending into a file it was never
    /// given, and — because the count bound is enforced by READING the journal
    /// and the read correctly answered empty — the counter pinned at zero and
    /// the 256-message bound never fired. Two doors disagreeing about what the
    /// file is, and a bound falling through the gap.
    ///
    /// `O_NOFOLLOW` guards the LAST component only. A `worker/` directory that
    /// has itself become a link still redirects both doors alike; that is a
    /// wider question than this one and is not answered here.
    private func write(_ value: some Encodable,
                       to file: URL) throws(DeclarationChannel.Refused) {
        guard var line = try? JSONEncoder().encode(value) else {
            throw .unwritable("the entry could not be encoded")
        }
        line.append(UInt8(ascii: "\n"))
        // Made on the way in rather than at the launch alone, because the one
        // directory that is NOT made by a launch is the one a `made()` channel
        // shares with its declaration — and a journal that refused to exist
        // would silence a worker for a directory nobody created.
        try? make()
        let descriptor = open(file.path,
                              O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            // A link, named as what it is. `ELOOP` here means the final
            // component was a symlink and the kernel refused to follow it —
            // saying only `strerror` would send a reader looking for a full
            // disk or a bad permission.
            throw .unwritable(errno == ELOOP || errno == EMLINK
                ? "the journal is a link rather than the file cowork made"
                : String(cString: strerror(errno)))
        }
        defer { close(descriptor) }
        guard Self.isTheFileCoworkMade(descriptor) else {
            throw .unwritable("the journal is not a regular file this user owns under one name")
        }
        let written = line.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
        guard written == line.count else {
            throw .unwritable("only \(written) of \(line.count) bytes reached the journal")
        }
    }

    /// Every entry a journal holds, in the order it was written.
    ///
    /// **A damaged line is skipped and never fatal.** These are bytes a worker
    /// wrote, so a half-written line is a thing that happens — a worker killed
    /// mid-write leaves one every time. Refusing the whole journal over it
    /// would lose the entries either side, which are the ones that explain what
    /// happened.
    private func read<Entry: Decodable>(_ file: URL, ceiling: Int) -> [Entry] {
        guard let bytes = boundedBytes(of: file, ceiling: ceiling) else { return [] }
        let decoder = JSONDecoder()
        return bytes.split(separator: UInt8(ascii: "\n"))
            .compactMap { try? decoder.decode(Entry.self, from: Data($0)) }
    }

    /// A journal's bytes, under a bound established before any are read.
    ///
    /// The same order the declaration's own read keeps: open without following
    /// a link, establish the type from the descriptor already held, read the
    /// size off that same descriptor, and only then spend memory.
    private func boundedBytes(of file: URL, ceiling: Int) -> Data? {
        let descriptor = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        guard Self.isTheFileCoworkMade(descriptor) else { return nil }
        var status = stat()
        guard fstat(descriptor, &status) == 0 else { return nil }
        // The count bound and the field bound together cap an honest journal
        // well under this; the file bound is what stops a worker that wrote to
        // the path by some other route from deciding what cowork spends.
        guard status.st_size <= ceiling else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        return try? handle.readToEnd()
    }

    /// THE THREE QUESTIONS BOTH DOORS ASK, spelled once so they cannot drift
    /// apart again.
    ///
    /// They are `DeclarationChannel.bounded()`'s own three, against the same
    /// reasoning: a regular file, so a pipe or a device or a directory is
    /// refused as what it is; owned by this user, so a file another account
    /// left on the path is not written into or believed; and with exactly one
    /// name, because a second hard link means the same bytes are reachable by
    /// a name cowork was never given.
    ///
    /// Asked of a descriptor this process already holds, never of the path
    /// again — a second resolution is a second answer, and the swap happens
    /// between them.
    private static func isTheFileCoworkMade(_ descriptor: Int32) -> Bool {
        var facts = stat()
        guard fstat(descriptor, &facts) == 0 else { return false }
        return facts.st_mode & S_IFMT == S_IFREG && facts.st_uid == geteuid()
            && facts.st_nlink == 1
    }
}

/// WHAT ONE LOOK AT A DISPATCH'S JOURNAL ESTABLISHED, bounded before a caller
/// is charged for it.
///
/// **A count and the most recent, never all of them.** A worker may say 256
/// things and each may be 4,096 bytes, and `status`, `wait`, `cancel` and
/// `finish` all render through one function of which `wait` is polled hardest.
/// Rendering the journal whole would put a megabyte on every poll — the exact
/// defect that bounding the task head was measured to fix, arriving by a new
/// route a fortnight later.
///
/// **The most RECENT, where the journal itself keeps the EARLIEST.** They
/// answer different questions and both answers are right. The journal's own
/// bound holds the first 256 because a journal that dropped the earliest
/// messages would lose the one explaining why the rest happened; a parent
/// polling a live worker is asking where it has got to.
///
/// **The elided ones are not fetchable, and that is stated rather than hidden.**
/// No tool pages this journal and none is added: a message is chatter, and a
/// worker with something a reader must have has `ask_parent` and `finish`. The
/// count says how many were left out so a reader knows it is not holding all of
/// them — the one thing `list`'s bounded preview ruling requires of a truncated
/// value.
public struct WorkerConversation: Equatable, Sendable {
    /// How many things the worker has said in total.
    public let said: Int
    /// The last `rendered` of them, in the order they were said.
    public let recent: [WorkerMessage]
    /// The question this worker is STOPPED on, or `nil` when it is working.
    public let pending: WorkerQuestion?

    /// How many messages a reply carries.
    ///
    /// Ten rather than all of them, and ten rather than one. Ten is more than
    /// almost any real worker says, so nothing is elided in the ordinary case;
    /// a worker that narrates every thought is exactly the case the bound is
    /// for, and it is the one where the earliest lines are least worth the
    /// poll.
    public static let rendered = 10

    public init(said: Int, recent: [WorkerMessage], pending: WorkerQuestion?) {
        self.said = said
        self.recent = recent
        self.pending = pending
    }

    /// How many of them a reader is not being shown.
    public var elided: Int { max(0, said - recent.count) }

    /// Whether there is anything at all to render.
    ///
    /// Silence rather than a block of zeroes, on the rule the liveness block
    /// keeps: a reader that has nothing to say says nothing, and a line stating
    /// the ordinary case is paid for by every reader of every record.
    public var isSilent: Bool { said == 0 && pending == nil }
}

/// Whatever can look at a dispatch's worker journal, or nothing.
///
/// OPTIONAL on `Status` for the reason `LiveMirrorReader` is: `DispatchRecords`
/// is a protocol with no root, so a reader built over an in-memory store has no
/// journal to read and must say nothing about one rather than report a worker
/// that said nothing.
public protocol WorkerJournalReader: Sendable {
    /// What one read established, or `nil` when there was nothing to read.
    ///
    /// `sealedWith` is the dispatch's own channel token, which the caller has
    /// because it is reading the record that names it. Without it the reader
    /// cannot tell this dispatch's worker's words from anybody else's writing
    /// into a directory whose path is `<root>/<id>/worker` — so it is a
    /// parameter rather than something this reader could look up, and it is
    /// passed from the record every caller already holds.
    func conversation(of id: DispatchID, sealedWith seal: String?) -> WorkerConversation?
}

/// The reader over a real records root.
///
/// It opens THREE FIXED PATHS under one directory named for the dispatch and
/// never lists anything, for the reason `FileSystemLiveMirrorReader` does not:
/// what a caller is told about a worker must not depend on what debris happens
/// to be in a directory.
public struct FileSystemWorkerJournalReader: WorkerJournalReader {
    private let root: URL

    /// Built from the STORE rather than from a path, so the root a reader looks
    /// under is the root the records are in by construction and cannot be a
    /// second copy of the same string that drifted.
    public init(records: FileSystemDispatchRecords) {
        root = records.rootDirectory
    }

    public func conversation(of id: DispatchID, sealedWith seal: String?)
        -> WorkerConversation?
    {
        let journal = WorkerJournal.of(id, under: root, sealedWith: seal)
        let said = journal.messages()
        let conversation = WorkerConversation(said: said.count,
                                              recent: Array(said.suffix(
                                                  WorkerConversation.rendered)),
                                              pending: journal.pending)
        // Nothing to say is nothing to say. A dispatch whose worker never used
        // the channel is the ordinary case, and it renders no block at all.
        return conversation.isSilent ? nil : conversation
    }
}

/// Why an answer was not delivered.
///
/// Typed and named, on the rule `TurnRefusal` keeps: every one of these is a
/// different thing for the caller to do about it, and a single "refused" would
/// send somebody looking for a question that is there under a number they got
/// wrong, or waiting for a worker that has gone.
public enum QuestionRefusal: Error, Equatable, Sendable {
    /// The worker is not waiting on anything. Its own case rather than
    /// `noSuchQuestion`, because there is no number that would have worked.
    case notAsking(DispatchID)
    /// A number that is not the one outstanding. There is no absent, zero,
    /// wildcard or latest question: a delayed answer naming the wrong one would
    /// release a worker holding the answer to something else, and the worker
    /// would carry on with it.
    case noSuchQuestion(named: Int, outstanding: Int)
    /// The dispatch has ended. The journal outlives the run, so a question is
    /// still in it after the worker has gone — and writing an answer there
    /// would be cowork accepting a reply for a process that exited and telling
    /// its caller it landed.
    case workerHasGone(DispatchID, state: DispatchState)
    /// This cowork has no durable root, so it has no journal to write into.
    /// Cowork's own limitation and never the caller's mistake.
    case noJournal(DispatchID)
    /// The answer is longer than a caller's message to a worker may be.
    ///
    /// Its own case, and added on 2026-09-04 because it was borrowing the
    /// CHILD's `message.too_long` — a refusal that names 4,096 bytes, at a door
    /// enforcing 1 MiB. A caller told the wrong number twice over cannot act on
    /// either. It carries both numbers so the sentence is checkable against
    /// what was sent.
    case tooLong(bytes: Int, limit: Int)
    /// The answer could not be written. Its own case for the reason
    /// `TurnRefusal.couldNotBeRecorded` has one: nothing about what the caller
    /// asked for was wrong — which is true again now that an oversized answer,
    /// which IS the caller's fault, has the case above.
    case couldNotBeWritten(String)

    public var message: String {
        switch self {
        case let .notAsking(id):
            "notAsking: dispatch \(id.value) has no question outstanding; its worker is "
                + "not waiting for anybody"
        case let .noSuchQuestion(named, outstanding):
            "noSuchQuestion: question \(named) is not the one outstanding; this worker is "
                + "waiting on question \(outstanding), and there is no latest or wildcard"
        case let .workerHasGone(id, state):
            "workerHasGone: dispatch \(id.value) is \(state.rawValue); the question in its "
                + "journal is history and there is nobody left to answer"
        case let .noJournal(id):
            "noJournal: this cowork has no durable records root, so dispatch \(id.value) "
                + "has no journal to answer into"
        case let .tooLong(bytes, limit):
            "tooLong: an answer of \(bytes) bytes is over the \(limit)-byte bound a "
                + "caller's message to a worker carries"
        case let .couldNotBeWritten(why):
            "couldNotBeWritten: \(why)"
        }
    }
}

/// One question a worker STOPPED to ask.
///
/// It is a different thing from a message and gets a different journal, for the
/// same reason `ask_parent` is a different tool from `tell_parent`: a reader
/// learns whether it must act from WHICH journal an entry is in, never by
/// reading prose to find out. A message nobody answers costs nothing; a
/// question nobody answers is a worker stopped for ever.
public struct WorkerQuestion: Equatable, Sendable, Codable {
    /// Which question this is within the dispatch, counted from 1.
    ///
    /// **Cowork's to mint, exactly as a turn identifier is.** The parent names
    /// it back when it answers, and there is no absent, zero, wildcard or
    /// latest question — a delayed answer that named none would settle a
    /// question the caller never saw.
    public let number: Int
    /// The worker's own words, bounded on the way in.
    public let text: String
    /// WHOSE QUESTION THIS IS — the dispatch's channel token, stamped by the
    /// journal on the way in and checked on the way out, on exactly the terms
    /// `WorkerMessage.token` is. A question costs more than a message when it is
    /// believed wrongly: it stops the caller's `wait` and asks a person
    /// something their worker never asked.
    public let token: String?

    public init(number: Int, text: String, token: String? = nil) {
        self.number = number
        self.text = text
        self.token = token
    }

    func sealed(with token: String?) -> WorkerQuestion {
        WorkerQuestion(number: number, text: text, token: token)
    }
}

/// What the parent said back to one of them.
public struct WorkerAnswer: Equatable, Sendable, Codable {
    /// The question this answers. Never absent: an answer that named no
    /// question would release whichever call the worker happened to be in.
    public let number: Int
    public let text: String

    public init(number: Int, text: String) {
        self.number = number
        self.text = text
    }
}
