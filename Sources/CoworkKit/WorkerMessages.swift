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
/// same reason, and it lives in the same directory so a detached run's messages
/// travel with its declaration under the records store rather than in a
/// temporary directory named after a pid that has since gone.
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

    public init(level: Level, text: String) {
        self.level = level
        self.text = text
    }
}

public extension DeclarationChannel {
    /// Where a worker appends what it has to say — `COWORK_MESSAGE_PATH`.
    var messageFile: URL { directory.appendingPathComponent("messages.jsonl") }

    /// The most a worker may say in one dispatch.
    ///
    /// A bound rather than a courtesy: the journal is read into memory by
    /// anything that reports on the dispatch, and a model that narrates every
    /// thought would otherwise decide how much a reader spends. Generous enough
    /// that no worker with something to say meets it.
    static var maximumMessages: Int { 256 }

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
    func send(_ message: WorkerMessage, token offered: String) throws(Refused) {
        guard constantTimeEqual(offered, token) else { throw .notOurs }
        let bytes = message.text.utf8.count
        guard bytes <= Self.maximumFieldBytes else { throw .tooLong(bytes) }
        guard countOfMessages() < Self.maximumMessages else { throw .tooMany }

        guard var line = try? JSONEncoder().encode(message) else {
            throw .unwritable("the message could not be encoded")
        }
        line.append(UInt8(ascii: "\n"))

        // O_APPEND, so two tool calls racing cannot interleave a line. The
        // offset move and the write are one operation to the kernel, which is
        // the only reason a journal with more than one writer is safe at all.
        let descriptor = open(messageFile.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            throw .unwritable(String(cString: strerror(errno)))
        }
        defer { close(descriptor) }
        let written = line.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
        guard written == line.count else {
            throw .unwritable("only \(written) of \(line.count) bytes reached the journal")
        }
    }

    /// Everything the worker has said so far, in the order it said it.
    ///
    /// **A damaged line is skipped and never fatal.** These are bytes a worker
    /// wrote, so a half-written line is a thing that happens — a worker killed
    /// mid-write leaves one every time. Refusing the whole journal over it
    /// would lose the messages either side, which are the ones that explain
    /// what happened.
    func messages() -> [WorkerMessage] {
        guard let bytes = boundedJournal() else { return [] }
        let decoder = JSONDecoder()
        return bytes.split(separator: UInt8(ascii: "\n"))
            .compactMap { try? decoder.decode(WorkerMessage.self, from: Data($0)) }
    }

    /// How many messages are already in the journal, for the count bound.
    ///
    /// Counted from what DECODES rather than from newlines: a torn final line
    /// is not a message, and letting it hold a slot would silence a worker one
    /// message early for a line nobody can read.
    private func countOfMessages() -> Int { messages().count }

    /// The journal's bytes, under a bound established before any are read.
    ///
    /// The same order the declaration's own read keeps: open without following
    /// a link, establish the type from the descriptor already held, read the
    /// size off that same descriptor, and only then spend memory.
    private func boundedJournal() -> Data? {
        let descriptor = open(messageFile.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var status = stat()
        guard fstat(descriptor, &status) == 0, (status.st_mode & S_IFMT) == S_IFREG else {
            return nil
        }
        // The count bound and the field bound together cap an honest journal
        // well under this; the file bound is what stops a worker that wrote to
        // the path by some other route from deciding what cowork spends.
        let ceiling = Self.maximumMessages * Self.maximumFieldBytes * 2
        guard status.st_size <= ceiling else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        return try? handle.readToEnd()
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
