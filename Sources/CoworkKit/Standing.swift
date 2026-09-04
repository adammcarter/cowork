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
        // The question — does this say anything, and does it fit — is
        // `UsableProse`'s, so this entrance cannot drift from the six others
        // that ask it. The ANSWER stays here: a caller of `admitting` branches
        // on `Refusal`, and handing it another type's vocabulary would make it
        // parse somebody else's words to learn about its own prose.
        switch UsableProse.judging(text, ceiling: ceilingBytes) {
        case .blank:
            throw .empty
        case let .oversized(bytes):
            throw .tooLarge(bytes: bytes, ceiling: ceilingBytes)
        case .usable:
            return text
        }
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
    var path: String { file.path }
    /// What makes the carrier THAT file. Read from the descriptor cowork
    /// created, never from the name — taken from the name it would be a claim
    /// about whatever answers to that string now.
    var identity: FileIdentity { file.identity }

    /// The mechanics of owning a per-dispatch file, which this carrier and the
    /// MCP config carrier share exactly. Held rather than reimplemented: the
    /// removal is an identity-checked `unlinkat` through a descriptor held since
    /// the claim, and a second copy of a deletion primitive is a second place
    /// for it to be pointed at the wrong thing.
    private let file: CarriedFile

    private init(_ file: CarriedFile) { self.file = file }

    /// Claim a carrier for this dispatch under the directory its record lives
    /// in, and write the prose into it verbatim.
    ///
    /// Verbatim means every byte: cowork does not truncate, reformat,
    /// summarise, re-encode or partially deliver standing prose, so a short
    /// write is a refusal rather than a smaller file.
    static func claiming(_ prose: String, under dispatchDirectory: URL) -> Claiming {
        switch CarriedFile.claiming(Array(prose.utf8), named: filename,
                                    inside: enclosureName, under: dispatchDirectory) {
        case let .claimed(file): .claimed(StandingCarrier(file))
        case let .refused(why): .refused(why)
        }
    }

    /// Take this dispatch's carrier away, and say what was observed.
    func relinquish() -> StandingEvidence.Cleanup {
        Self.observed(file.relinquish())
    }

    /// Take away a carrier a DEAD dispatch left behind, from the durable claim
    /// its record carries.
    static func reclaiming(_ claim: StandingEvidence.Claim) -> StandingEvidence.Cleanup {
        observed(CarriedFile.reclaiming(path: claim.path, identity: claim.identity))
    }

    /// The shared vocabulary in this carrier's own words. One mapping, total, so
    /// a fourth outcome could not be added below and quietly read as one of
    /// these three.
    private static func observed(_ cleanup: CarriedFile.Cleanup) -> StandingEvidence.Cleanup {
        switch cleanup {
        case .removed: .removed
        case .alreadyAbsent: .alreadyAbsent
        case .failed: .failed
        }
    }
}
