//: @use-case:dispatch.standing.the_carrier_lives_in_coworks_own_records_and_never_in_the_users_tree
import Foundation
import Testing

/// The journey for
/// `dispatch.standing.the_carrier_lives_in_coworks_own_records_and_never_in_the_users_tree`.
///
/// **Round 1 killed the original shape and it was right.** A standing file
/// sitting in the workspace for the worker's whole life is a file an agent will
/// commit: these workers run `git add -A && git commit` as ordinary behaviour,
/// and `0600` does not stop the same user's git from staging it. Removing the
/// file at settlement is far too late — the commit already happened.
///
/// ```
///   BEFORE                              AFTER
///   ──────                              ─────
///   {workspace}/.cowork-standing.md     <records>/<id>/…
///   inside the user's repository        outside every repository
///        │                                   │
///        └── committable for the whole       └── and nothing is ever
///            life of the dispatch                written into the tree
/// ```
///
/// The workspace half is the one that has to be measured rather than reasoned
/// about, so the fixture GRANTS a workspace and then looks at it: a build that
/// honoured the shipped `{workspace}` anchor would put the prose exactly where
/// round 1 found it, and every other assertion in this slice would still pass.
///
/// Round 3's half is here too. With the carrier in the records root there is no
/// workspace-based refusal left: a `{workspace}` anchor is not a location this
/// bite honours, so `standing` with `workspace = null` simply works.
@Suite
struct TheCarrierLivesInCoworksOwnRecordsJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private func granted() throws -> URL {
        let directory = URL(fileURLWithPath: stage.path("tree"))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func configured() throws -> [String: String] {
        let worker = try stage.standingWorker("recorder")
        return try stage.configured(stage.standingBackend("rules", running: worker))
    }

    /// Every file under a directory, whatever its name, with its bytes.
    ///
    /// The whole tree rather than one expected filename: the claim is that
    /// NOTHING is written into the user's directory, and a journey that looked
    /// only for `.cowork-standing.md` would miss a build that chose another
    /// name — which is the same leak wearing a different label.
    private func everythingUnder(_ directory: URL) -> [String: Data] {
        var found: [String: Data] = [:]
        let walker = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey])
        while let entry = walker?.nextObject() as? URL {
            guard (try? entry.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
            else { continue }
            found[entry.path] = FileManager.default.contents(atPath: entry.path) ?? Data()
        }
        return found
    }

    @Test func `writes nothing into the workspace it granted the worker`() throws {
        #expect(nothingWasInterpreted, "the canary was already there before this test ran")
        let tree = try granted()

        let outcome = try standingDispatch("work", to: "rules", prose: conspicuousProse,
                                           workspace: tree.path, in: try configured())

        let witness = stage.witness("recorder")
        #expect(!outcome.wasRefused, """
            a granted workspace is not a reason to refuse standing prose: \(outcome.refusal)
            """)
        #expect(witness.ran, "no worker ran, so nothing proved anything: \(witness.summary)")

        // The leak, measured where it would happen. A worker running
        // `git add -A && git commit` here must have nothing to stage.
        let left = everythingUnder(tree)
        #expect(left.isEmpty, """
            \(left.count) file(s) were written into the granted workspace, which is a worker's \
            ordinary commit material: \(left.keys.sorted())
            """)

        #expect(realPath(witness.carrier).hasPrefix(stage.recordsRoot + "/"), """
            the carrier is not under cowork's own records — `\(witness.carrier)` against \
            `\(stage.recordsRoot)`. Resolved location, never a lexical comparison: a records \
            root reachable through a symlink into a repository puts the prose straight back \
            where round 1 found it.
            """)
        #expect(realPath(witness.carrier).contains("/\(outcome.id)/"), """
            the carrier is not under THIS dispatch's own directory: `\(witness.carrier)` \
            names no `\(outcome.id)`
            """)

        #expect(nothingWasInterpreted,
                "a payload naming \(standingCanary) was interpreted rather than carried")
    }

    @Test func `proceeds with no workspace at all, and the carrier still has a home`() throws {
        // Round 3's red test, written exactly as it was asked for: a row whose
        // `standing_file` carries the shipped `{workspace}` anchor, dispatched
        // unconfined, must reach carrier creation under `<records>/<id>/` rather
        // than being refused for a workspace it does not need. Refusing here
        // would be cowork stating a reason its own design establishes is false.
        #expect(nothingWasInterpreted, "the canary was already there before this test ran")

        let outcome = try standingDispatch("work", to: "rules", prose: conspicuousProse,
                                           workspace: NSNull(), in: try configured())

        let witness = stage.witness("recorder")
        #expect(!outcome.wasRefused, """
            an unconfined dispatch was refused standing prose, and the carrier has a home \
            whether or not the dispatch has a directory: \(outcome.refusal)
            """)
        #expect(witness.ran, "no worker ran: \(witness.summary)")
        #expect(realPath(witness.carrier).hasPrefix(stage.recordsRoot + "/"), """
            `\(witness.carrier)` is not under `\(stage.recordsRoot)`
            """)
        #expect(witness.prose == Data(conspicuousProse.utf8),
                "and the prose is there to be read: \(witness.summary)")

        #expect(nothingWasInterpreted,
                "a payload naming \(standingCanary) was interpreted rather than carried")
    }

    @Test func `leaves the carrier readable by nobody but its owner`() throws {
        #expect(nothingWasInterpreted, "the canary was already there before this test ran")

        let outcome = try standingDispatch("work", to: "rules", prose: conspicuousProse,
                                           in: try configured())

        let witness = stage.witness("recorder")
        #expect(!outcome.wasRefused, "\(outcome.refusal)")
        #expect(witness.mode == "600", """
            the carrier's permissions were `\(witness.mode)` while the worker held it, not \
            `600`. It is prose a caller wrote for one worker, and every other process on this \
            machine reads argv: \(witness.summary)
            """)

        #expect(nothingWasInterpreted,
                "a payload naming \(standingCanary) was interpreted rather than carried")
    }
}
//: @use-case:end dispatch.standing.the_carrier_lives_in_coworks_own_records_and_never_in_the_users_tree
