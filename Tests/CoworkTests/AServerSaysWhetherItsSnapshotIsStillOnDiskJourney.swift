//: @use-case:dispatch.configuration.a_server_says_whether_its_snapshot_is_still_on_disk
import Foundation
import Testing

/// The journey for `dispatch.configuration.a_server_says_whether_its_snapshot_is_still_on_disk`.
///
/// **A LONG-RUNNING SERVER FREEZES ITS CONFIGURATION FOR LIFE, AND SAID
/// NOTHING.** `main.swift` acquires a `ConfigurationSource` once, at startup,
/// and holds it for the process lifetime. That is deliberate and it is right —
/// re-resolving the pathname is exactly what would let somebody else choose
/// which file the name means, and `ConfigurationSource` says so where the
/// directory handle is held. Nothing here changes it.
///
/// What was missing is the ADMISSION. Roughly a dozen cowork servers run on one
/// developer machine at once, each holding whatever `~/.cowork/config.toml` said
/// when it started. An edit reaches none of them, every one of them keeps
/// quoting `configuration-snapshot-revision` as though it described something
/// current, and a reader comparing that word against the file in front of them
/// has no way to learn which of the two is stale. ADR 001 clause 7's rule points
/// straight at it: "nobody looked" is not nothing, and neither is "this is what
/// I read some hours ago".
///
/// **The smallest honest fix is to LOOK AND SAY, not to reload.** Reloading
/// would mean a running server changing what it does underneath dispatches
/// already launched against the old snapshot, and re-resolving the path is the
/// thing the walk exists to prevent. Detecting is cheaper and truer: cowork
/// re-reads the file through the DIRECTORY HANDLE IT ALREADY HOLDS — never by
/// resolving the pathname again — and says whether the bytes still match.
///
/// **Bytes, and never the modification time.** A `touch`, a `chmod`, an editor
/// writing the same content back, or a checkout restoring an identical file are
/// all things that move the mtime and change nothing a reader cares about. A
/// line that cried stale for those would be a line readers learn to ignore, and
/// a warning nobody reads is worse than no warning — it converts a real one into
/// noise. `rewrittenIdentically` below is the arm that pins this: it replaces
/// the file, giving it a new modification time AND a new inode, with byte-
/// identical content, and the answer must still be `unchanged`.
///
/// **Scoped to `capabilities` on purpose.** That is where a server describes
/// ITSELF and quotes its own snapshot. A `status` reply's
/// `configuration-snapshot-revision` is a historical fact about the dispatch
/// that ran — correctly frozen, and correctly not a claim about now — so mixing
/// a live staleness clock into it would be answering a question nobody asked
/// there.
@Suite
struct AServerSaysWhetherItsSnapshotIsStillOnDiskJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// The key the answer states, and the two words it can carry.
    static let key = "configuration-file"
    static let unchanged = "unchanged"
    static let changed = "changed"

    /// What happens to the file while the server is running.
    enum Edit: String, Sendable, CustomTestStringConvertible {
        /// Nothing at all. The baseline, without which every other arm could be
        /// satisfied by a build that always says `changed`.
        case untouched
        /// The SAME BYTES written again. New modification time, new inode, and
        /// nothing a reader cares about is different — so the honest answer is
        /// still `unchanged`. This is the arm that makes the answer a claim
        /// about content rather than about the filesystem's bookkeeping.
        case rewrittenIdentically
        /// A real edit: a second backend the running server has never heard of.
        case changed

        var expected: String {
            switch self {
            case .untouched, .rewrittenIdentically: AServerSaysWhetherItsSnapshotIsStillOnDiskJourney.unchanged
            case .changed: AServerSaysWhetherItsSnapshotIsStillOnDiskJourney.changed
            }
        }

        var testDescription: String { rawValue }
    }

    @Test(arguments: [Edit.untouched, Edit.rewrittenIdentically, Edit.changed])
    func `a running server says whether the file still matches what it read`(_ edit: Edit) throws {
        let worker = try stage.script("frozen", "printf 'FROZEN JOURNEY\\n'")
        let original = stage.backend("frozen", running: worker)
        let environment = try stage.configured(original)
        let file = stage.path("config.toml")

        // BOTH READS IN ONE SESSION, and that is the whole design of this
        // fixture. The claim is about a server that is STILL RUNNING while the
        // file underneath it moves; a second process would read the new file and
        // report a snapshot that is genuinely current, which is a different
        // situation and not the one that bites.
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "capabilities", [:]) },
            { _ in
                switch edit {
                case .untouched:
                    break
                case .rewrittenIdentically:
                    try? original.write(toFile: file, atomically: true, encoding: .utf8)
                case .changed:
                    try? (original + stage.backend("arrived", running: worker))
                        .write(toFile: file, atomically: true, encoding: .utf8)
                }
                return .call(id: 3, "capabilities", [:])
            },
        ], environment: environment)

        let before = try #require(replies[2]).text
        let after = try #require(replies[3]).text

        // THE STAGING. Both reads answered, and the first one saw an untouched
        // file whatever this arm goes on to do to it.
        #expect(!(replies[2]?.isError ?? true), "the first capabilities call was refused: \(before)")
        #expect(!(replies[3]?.isError ?? true), "the second capabilities call was refused: \(after)")
        #expect(field(Self.key, in: before)?.hasPrefix(Self.unchanged) == true, """
        the FIRST read, taken before this arm touched anything, does not say the file is \
        unchanged — so the baseline is wrong and nothing below means anything: \(before)
        """)

        // AND THAT THE SERVER REALLY DID NOT RELOAD. Without this the whole row
        // could be satisfied by a build that quietly re-read the file, which
        // would be a much larger and much worse change than the one being made:
        // a running server changing what it does underneath dispatches already
        // launched against the old snapshot.
        let revisionBefore = field("configuration-snapshot-revision", in: before)
        let revisionAfter = field("configuration-snapshot-revision", in: after)
        #expect(revisionBefore != nil, "no snapshot revision in the first answer: \(before)")
        #expect(revisionBefore == revisionAfter, """
        the snapshot revision MOVED while the server was running — `\(revisionBefore ?? "nothing")` \
        then `\(revisionAfter ?? "nothing")`. This server is reloading its configuration, which is \
        not what this row asks for and is worse than what it replaces: dispatches already launched \
        under the old snapshot would be described by a file they never ran against. Detect and \
        say, never reload: \(after)
        """)

        if edit == .changed {
            // The fixture really did change the file, checked at the filesystem
            // rather than assumed from the write having not thrown.
            #expect((try? String(contentsOfFile: file, encoding: .utf8)) != original,
                    "this arm never actually edited the file, so it is measuring nothing")
        }

        // THE MEASUREMENT.
        let said = field(Self.key, in: after)
        #expect(said != nil, """
        the answer does not say whether the configuration this server is quoting is still the one \
        on disk. `main.swift` acquires the source once and holds it for the process lifetime, so \
        every edit made since this server started has reached nothing — and a reader comparing \
        `configuration-snapshot-revision` against the file in front of them cannot tell which of \
        the two is stale. ADR 001 clause 7: "nobody looked" is not nothing: \(after)
        """)
        #expect(said?.hasPrefix(edit.expected) == true, """
        after `\(edit.rawValue)` the answer says `\(said ?? "nothing")` and it must open with \
        `\(edit.expected)`. \(edit == .rewrittenIdentically ? """
        THIS ARM REWROTE THE FILE WITH BYTE-IDENTICAL CONTENT, giving it a new modification time \
        and a new inode. Nothing a reader cares about differs, so the honest answer is unchanged — \
        a build comparing timestamps or inodes cries stale for a touch, a chmod, an editor writing \
        the same bytes back, or a checkout, and a warning that fires for those is one readers learn \
        to ignore.
        """ : "")
        \(after)
        """)
    }
}

//: @use-case:end dispatch.configuration.a_server_says_whether_its_snapshot_is_still_on_disk
