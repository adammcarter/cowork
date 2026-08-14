import Darwin
import Foundation

/// Prose the caller wants the worker to see on EVERY turn, and the two facts
/// about it cowork decides before anything is written or sent (ADR 025).
///
/// Cowork carries it and never reads it. It does not know what an instruction
/// is, and could not tell a good one from a bad one — so the only things it has
/// an opinion about are the two that make delivery impossible: prose that
/// instructs nothing, and prose it would have to cut.
public enum StandingProse {

    /// The bound, in bytes of UTF-8. Prose over it is REFUSED rather than
    /// trimmed: ADR 025 clause 2 forbids partial delivery, and a truncated RULE
    /// is worse than an absent one — "never delete without asking" cut in half
    /// is an instruction to delete.
    public static let ceilingBytes = 64 * 1024

    /// The caller's prose cannot be delivered, and nothing was attempted.
    ///
    /// Both refusals are facts about the PROSE and not about a carrier, so they
    /// apply to a model dispatch exactly as they apply to a worker. A build that
    /// checked them on the CLI path alone would put a caller's 65537 bytes on
    /// the wire.
    public enum Refusal: Error, Equatable, Sendable {
        case empty
        case tooLarge(bytes: Int, ceiling: Int)

        /// The word a caller branches on. A refusal a caller cannot branch on
        /// is a refusal in English only.
        public var name: String {
            switch self {
            case .empty: "standing.empty"
            case .tooLarge: "standing.too-large"
            }
        }

        public var message: String {
            switch self {
            case .empty:
                """
                \(name): standing instructions that instruct nothing. There is no worker for \
                whom an empty rule is the requested outcome — leave `standing` out to dispatch \
                without any.
                """
            case let .tooLarge(bytes, ceiling):
                """
                \(name): \(bytes) bytes of standing instructions against a \(ceiling)-byte \
                ceiling. Refused rather than trimmed: cowork does not partially deliver what it \
                carries, and a rule cut in half is worse than an absent one.
                """
            }
        }
    }

    /// The caller's prose, or why it cannot be carried. Answered BEFORE any
    /// side effect — no file, no spawn, no request.
    public static func admitting(_ text: String) throws(Refusal) -> String {
        // BLANK IS NOT PRESENT. `isEmpty` alone admitted a rule set made of
        // spaces, and the worker was handed a file of whitespace on every turn
        // — instructions that instruct nothing, which is the shape this refusal
        // exists to catch.
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw .empty
        }
        let bytes = text.utf8.count
        // `<=`, deliberately. A bound refuses what is OVER it and nothing else;
        // an off-by-one here silently denies the largest legal payload.
        guard bytes <= ceilingBytes else {
            throw .tooLarge(bytes: bytes, ceiling: ceilingBytes)
        }
        return text
    }
}

/// What cowork DID about one dispatch's standing prose — and never what the
/// worker read.
///
/// Round 1 finding 3 caught the design contradicting itself: it admitted that
/// cowork can never watch an agent load a file, then claimed the record shows
/// what the worker "actually received". Only one of those can be true, and it is
/// the first. So every field here is a stage cowork itself observed, and the
/// record stops there.
public struct StandingEvidence: Equatable, Sendable {

    /// How the prose was put in front of the worker.
    ///
    /// `argv` is derived from the ARGUMENT ARRAY cowork actually launched, never
    /// from the presence of a configuration key: round 4's gap was precisely a
    /// build that recorded the claim from the row rather than from the launch.
    public enum Carriage: String, Equatable, Sendable {
        /// The carrier's path entered the argv of the process cowork started.
        case argv
        /// The prose itself rode in the request cowork sent. A DIFFERENT claim
        /// from the CLI carrier's rather than a stronger one — it is about the
        /// request, and says nothing about the model.
        case request
    }

    /// What taking the carrier away came to, as an outcome cowork OBSERVED.
    ///
    /// Round 1 finding 4 put all three in the vocabulary precisely so a
    /// settlement cannot report a removal it did not perform, and so a caller
    /// can branch on which of the three happened.
    public enum Cleanup: String, Equatable, Sendable {
        /// Cowork unlinked the file identity it created.
        case removed
        /// There was nothing of cowork's left to unlink — the worker tidied it,
        /// or replaced it with something that is not cowork's to remove.
        case alreadyAbsent = "already_absent"
        /// Cowork tried, and the filesystem said no. A removal that failed is a
        /// fact about this dispatch, in the same way a teardown failure is.
        case failed
    }

    /// The carrier as a LATER process can find it again: the name it was
    /// created under, and what makes it that file rather than whatever now
    /// answers to the name.
    ///
    /// Durable on purpose. Cowork can be SIGKILLed between writing the file and
    /// settling, and an orphan nobody can identify is one no later station may
    /// safely remove.
    public struct Claim: Equatable, Sendable {
        public let path: String
        public let identity: FileIdentity

        public init(path: String, identity: FileIdentity) {
            self.path = path
            self.identity = identity
        }
    }

    /// The prose itself, retained with the dispatch (ADR 025 clause 10) so a
    /// later reader can see what constraints the work was done under.
    public let prose: String
    /// How many bytes of it the caller supplied. One fact carrying its own
    /// size, rather than a bare token beside a separate count.
    public let requestedBytes: Int
    /// The carrier cowork claimed, or `nil` where there is none to claim — an
    /// endpoint dispatch has no worker to hand a path to.
    public let claim: Claim?
    /// How the prose reached the worker, or `nil` where cowork established no
    /// such thing. Absent rather than guessed: a claim about argv that argv
    /// does not bear out is the false claim this whole slice exists to prevent.
    public let carriage: Carriage?
    /// What became of the carrier, once something has looked. `nil` while the
    /// dispatch is still live, because nothing has looked yet.
    public let cleanup: Cleanup?

    public init(prose: String, requestedBytes: Int, claim: Claim? = nil,
                carriage: Carriage? = nil, cleanup: Cleanup? = nil) {
        self.prose = prose
        self.requestedBytes = requestedBytes
        self.claim = claim
        self.carriage = carriage
        self.cleanup = cleanup
    }

    /// This evidence, now that the carrier has been claimed and the argv it was
    /// offered in has been launched.
    func carried(_ claim: Claim?, offeredAs carriage: Carriage?) -> StandingEvidence {
        StandingEvidence(prose: prose, requestedBytes: requestedBytes, claim: claim,
                         carriage: carriage, cleanup: cleanup)
    }

    /// This evidence, with the cleanup outcome somebody actually observed.
    func cleanedUp(_ cleanup: Cleanup) -> StandingEvidence {
        StandingEvidence(prose: prose, requestedBytes: requestedBytes, claim: claim,
                         carriage: carriage, cleanup: cleanup)
    }
}

/// The file one dispatch's standing prose lives in — CLAIMED, never merely
/// written.
///
/// Two dispatches writing one documented filename would have the second
/// overwrite the first's rules and then delete them while the first was still
/// running, so the path is per-dispatch and taken exclusively before any launch:
///
/// ```
///   created exclusively, never following a symlink
///   a path that already exists is a REFUSAL, never something to adopt
///   cowork unlinks the file IDENTITY it created, never whatever now sits at
///     the name — a worker may have replaced it
/// ```
///
/// **It lives under cowork's own records and never in the caller's tree.** A
/// standing file sitting in the workspace for the worker's whole life is a file
/// an agent will commit: these workers run `git add -A && git commit` as
/// ordinary behaviour, and `0600` does not stop the same user's git from staging
/// it. Removing it at settlement is far too late — the commit already happened.
final class StandingCarrier: Sendable {

    /// The one name cowork ever gives a carrier, inside a directory it minted
    /// for this dispatch alone. A name is enough to keep two dispatches apart
    /// because the DIRECTORY already is: identifiers are minted, never supplied.
    static let filename = "standing.md"

    /// The carrier's own directory inside the dispatch's. It exists so the
    /// write bit can come off ONE directory that holds nothing but the carrier
    /// — the record and the sealed output live beside it and cowork must go on
    /// writing those.
    static let enclosureName = "standing"

    /// What claiming a path came to. A refusal carries its reason because the
    /// dispatch ends on it, and "cowork could not do its part" is worthless
    /// without saying which part.
    enum Claiming {
        case claimed(StandingCarrier)
        case refused(String)
    }

    /// The name the worker is pointed at. A weaker fact than the descriptor
    /// beside it, and reported rather than acted on.
    let path: String
    /// What makes the carrier THAT file. Read from the descriptor cowork
    /// created, never from the name — taken from the name it would be a claim
    /// about whatever answers to that string now.
    let identity: FileIdentity
    /// The dispatch's own directory, held open from the claim to the cleanup.
    ///
    /// Held rather than reopened, because cleanup must not re-resolve a path a
    /// worker has had the whole dispatch to interfere with: every component
    /// above the carrier stays the one cowork claimed under, whatever the names
    /// point at by then.
    private let directory: OpenDirectory

    private init(path: String, identity: FileIdentity, directory: OpenDirectory) {
        self.path = path
        self.identity = identity
        self.directory = directory
    }

    /// Claim a carrier for this dispatch under the directory its record lives
    /// in, and write the prose into it verbatim.
    ///
    /// Verbatim means every byte: cowork does not truncate, reformat,
    /// summarise, re-encode or partially deliver standing prose, so a short
    /// write is a refusal rather than a smaller file.
    static func claiming(_ prose: String, under dispatchDirectory: URL) -> Claiming {
        // A directory of the carrier's own, holding nothing else — which is
        // what lets the write bit come off it below without locking cowork out
        // of the record and the sealed output that live beside it.
        let enclosure = dispatchDirectory.appendingPathComponent(enclosureName)
        if mkdir(enclosure.path, 0o700) != 0, errno != EEXIST {
            return .refused("\(enclosure.path) could not be minted: \(reason())")
        }
        let directory = open(enclosure.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard directory >= 0 else {
            return .refused("\(enclosure.path) could not be opened: \(reason())")
        }
        let held = OpenDirectory(directory)
        // O_EXCL and O_NOFOLLOW together: exclusive creation is what makes an
        // existing path a REFUSAL rather than something to overwrite, and it is
        // also what stops the final component being a symlink pointing back
        // into the caller's tree.
        let file = openat(directory, filename,
                          O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else {
            let why = reason()
            held.close()
            return .refused("\(dispatchDirectory.appendingPathComponent(filename).path) "
                + "could not be claimed: \(why)")
        }
        defer { close(file) }

        var written = 0
        let bytes = Array(prose.utf8)
        while written < bytes.count {
            let put = bytes[written...].withUnsafeBufferPointer {
                Darwin.write(file, $0.baseAddress, $0.count)
            }
            // A signal is not a failure to write; anything else is, and a
            // partial carrier is prose cowork would be delivering in pieces.
            if put < 0, errno == EINTR { continue }
            guard put > 0 else {
                let why = reason()
                held.close()
                _ = unlinkat(directory, filename, 0)
                return .refused("\(prose.utf8.count) bytes could not be written whole: \(why)")
            }
            written += put
        }

        var attributes = stat()
        guard fstat(file, &attributes) == 0 else {
            let why = reason()
            held.close()
            _ = unlinkat(directory, filename, 0)
            return .refused("the carrier's identity could not be read: \(why)")
        }

        // THE SWAP IS MADE UNREPRESENTABLE, NOT MERELY DETECTED.
        //
        // An identity check answers "is this still my file?" and is worth
        // having, but it is a question asked and then acted on — two steps,
        // with a gap. Taking the write bit off the directory removes the
        // OPERATION instead: a worker cannot create, rename or unlink an entry
        // in a directory it may not write to, so there is nothing to swap and
        // no gap to swap in. `0o500` still lets the worker traverse and open
        // the carrier, which is the only thing it was ever given the path for.
        //
        // A deliberate same-uid worker can chmod this back — it runs as the
        // user and ADR 002 clause 10 says plainly that hostile same-uid
        // isolation is not a v1 goal. What this buys is that every ORDINARY
        // path to the hazard is closed by the filesystem rather than by
        // cowork's vigilance, and the identity check below stays as the second
        // lock rather than the only one.
        guard fchmod(directory, 0o500) == 0 else {
            let why = reason()
            held.close()
            _ = unlinkat(directory, filename, 0)
            return .refused("the carrier's directory could not be sealed: \(why)")
        }
        return .claimed(StandingCarrier(
            path: enclosure.appendingPathComponent(filename).path,
            identity: identity(of: attributes), directory: held))
    }

    /// Take this dispatch's carrier away, and say what was observed.
    ///
    /// The directory descriptor is given up here and only here, so a carrier
    /// costs one descriptor for the life of its dispatch and never longer.
    func relinquish() -> StandingEvidence.Cleanup {
        defer { directory.close() }
        // The write bit goes back on before cowork removes its own file: the
        // seal is there to stop a WORKER swapping the entry, not to stop
        // cowork tidying up after it. Through the held descriptor, so this
        // re-opens no path a worker has had the dispatch to interfere with.
        directory.whileOpen { _ = fchmod($0, 0o700) }
        // `failed` for a handle already given up, because it is the honest
        // answer: nothing looked, so nothing may claim the file is gone.
        return directory.whileOpen { Self.unlinking(Self.filename, in: $0, matching: identity) }
            ?? .failed
    }

    /// Take away a carrier a DEAD dispatch left behind, from the durable claim
    /// its record carries.
    ///
    /// The same rule as `relinquish` with the one thing this process cannot
    /// have: no run of cowork can reopen another's descriptor, so the directory
    /// is opened by name here. The identity check is what still makes the
    /// removal cowork's own file rather than whatever now sits at the name.
    static func reclaiming(_ claim: StandingEvidence.Claim) -> StandingEvidence.Cleanup {
        let carrier = URL(fileURLWithPath: claim.path)
        let directory = open(carrier.deletingLastPathComponent().path,
                             O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard directory >= 0 else { return errno == ENOENT ? .alreadyAbsent : .failed }
        defer { close(directory) }
        // The enclosure a dead dispatch left behind is still sealed against
        // writing; the run that reclaims it has to give itself the write bit
        // back, exactly as the owning run does.
        _ = fchmod(directory, 0o700)
        return unlinking(carrier.lastPathComponent, in: directory, matching: claim.identity)
    }

    // MARK: -

    /// Unlink the file cowork created, and NOTHING else that may now answer to
    /// its name.
    ///
    /// Everything here goes through the held directory descriptor rather than
    /// through the pathname: `fstatat` and `unlinkat` resolve one component
    /// inside a directory this process has held since the claim, so nothing
    /// above the carrier can be swapped for somewhere else between the two.
    ///
    /// **What that does not buy, said plainly.** macOS has no `funlinkat`, so
    /// there is no way to name an INODE in a removal — the identity is compared
    /// and then one component is unlinked, and those are two syscalls. A worker
    /// that replaced the name in the instant between them would have its
    /// replacement removed. The reachable half of the hazard is closed: a
    /// carrier a worker replaced at any other moment is left strictly alone, and
    /// the settlement says `already_absent` rather than claiming a removal it
    /// did not perform.
    private static func unlinking(_ name: String, in directory: Int32,
                                  matching identity: FileIdentity) -> StandingEvidence.Cleanup {
        var attributes = stat()
        guard fstatat(directory, name, &attributes, AT_SYMLINK_NOFOLLOW) == 0 else {
            // Gone is not an error. Calling it one would put a false red in a
            // record a caller branches on — a worker tidying a temporary file
            // it was handed is ordinary.
            return errno == ENOENT ? .alreadyAbsent : .failed
        }
        // A pathname that now names something else is not cowork's to remove.
        // Blind removal here would be a deletion primitive pointed at whatever
        // the worker chose to put there.
        guard Self.identity(of: attributes) == identity else { return .alreadyAbsent }
        guard unlinkat(directory, name, 0) == 0 else {
            return errno == ENOENT ? .alreadyAbsent : .failed
        }
        return .removed
    }

    private static func identity(of attributes: stat) -> FileIdentity {
        FileIdentity(device: UInt64(UInt32(bitPattern: attributes.st_dev)),
                     inode: UInt64(attributes.st_ino))
    }

    /// The last error, in words. Read once and immediately: `errno` is the most
    /// perishable value in the process.
    private static func reason() -> String {
        String(cString: strerror(errno))
    }
}
