@testable import CoworkKit
import Foundation
import Testing

/// Retention cleanup is not allowed to erase unresolved evidence.
///
/// **ADR 020 clause 12 and ADR 021 clause 15 both say it, in their own words** —
/// *"active dispatches and records with containment, persistence, control, or
/// output faults are retained until a documented policy says they are
/// resolved."* Until 2026-08-15 neither sweep read a record at all.
///
/// `SealedOutputQuota.reclaim` ordered by seal sequence; `SealedTranscriptAge`
/// ordered by age. Neither file mentioned a fault. So **the transcript somebody
/// was going to need was deleted by exactly the rule that deletes a routine
/// success** — a dispatch that ended `containment: fault` was reclaimed the
/// moment it happened to be the oldest thing on the root.
///
/// Three existing suites cover the ceiling, the reclamation order and the
/// record-survives rule, and all three stop exactly short of this. It is the
/// shape this project keeps finding: a test one step to the side of its rule.
///
/// **The trade-off is deliberate and it is the ADRs'.** A root full of faulted
/// records will sit over its ceiling rather than lose them; a ceiling is a disk
/// policy and this is somebody's only account of what went wrong. `reclaim`
/// returns the usage that remains, so a caller who cares can see the ceiling
/// was not reached rather than being told nothing.
@Suite
struct RetentionNeverErasesUnresolvedEvidenceTests {

    /// One dispatch directory: a sealed generation, and whatever record —
    /// or absence of one — the test is about.
    private func root(_ dispatches: [(name: String, bytes: Int, record: String?)]) throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("retention-\(UUID().uuidString)")
        for dispatch in dispatches {
            let home = root.appendingPathComponent(dispatch.name)
            try FileManager.default.createDirectory(
                at: home.appendingPathComponent("output"), withIntermediateDirectories: true)
            try Data(repeating: UInt8(ascii: "x"), count: dispatch.bytes)
                .write(to: home.appendingPathComponent("output").appendingPathComponent("g_1"))
            if let record = dispatch.record {
                try Data(record.utf8).write(to: home.appendingPathComponent("record.json"))
            }
        }
        return root
    }

    private func present(_ root: URL) -> [String] {
        SealedOutputQuota.occupants(under: root).map(\.file.lastPathComponent).sorted()
    }

    private static let clean = #"{"state":"succeeded","containment":"clean","settlement":"complete"}"#
    private static let faulted = #"{"state":"failed","containment":"fault","settlement":"complete"}"#
    private static let uncertain =
        #"{"state":"succeeded","containment":"clean","settlement":"persistence_uncertain"}"#
    private static let running = #"{"state":"running","containment":"pending","settlement":"pending"}"#

    // MARK: The quota

    @Test func `the oldest generation goes, unless its record still holds a fault`() throws {
        // `d_000` is first in reclamation order and would have gone first.
        // It carries the fault, so the sweep must step over it and take the
        // clean one behind it instead.
        let root = try root([("d_000", 400, Self.faulted), ("d_001", 400, Self.clean)])
        defer { try? FileManager.default.removeItem(at: root) }

        _ = SealedOutputQuota.reclaim(under: root, ceiling: 500)

        #expect(present(root) == ["g_1"], "exactly one generation should have gone")
        #expect(SealedOutputQuota.holdsUnresolvedEvidence(
            at: root.appendingPathComponent("d_000")), """
        the faulted dispatch's generation was the one deleted. It is the only account of what \
        went wrong, and age is no reason to lose it.
        """)
        #expect(FileManager.default.fileExists(
            atPath: root.appendingPathComponent("d_000/output/g_1").path),
            "the faulted record's transcript survives")
    }

    @Test func `a root of nothing but faults sits over its ceiling rather than losing them`()
        throws {
        // The trade-off, made explicit. A ceiling is a disk policy; this is
        // evidence. `reclaim` returns what the root will still report, so the
        // unmet ceiling is VISIBLE rather than silent.
        let root = try root([("d_000", 400, Self.faulted), ("d_001", 400, Self.faulted)])
        defer { try? FileManager.default.removeItem(at: root) }

        let left = SealedOutputQuota.reclaim(under: root, ceiling: 100)

        #expect(left == 800, "the caller is told the ceiling was not reached")
        #expect(present(root).count == 2, "and nothing was spent to pretend otherwise")
    }

    @Test func `a dispatch that has not ended is held too`() throws {
        // "Active dispatches AND records with faults", in both clauses. A live
        // dispatch's generation is not history yet.
        let root = try root([("d_000", 400, Self.running), ("d_001", 400, Self.clean)])
        defer { try? FileManager.default.removeItem(at: root) }

        _ = SealedOutputQuota.reclaim(under: root, ceiling: 500)

        #expect(FileManager.default.fileExists(
            atPath: root.appendingPathComponent("d_000/output/g_1").path),
            "a running dispatch's transcript is not ordinary completed history")
    }

    @Test func `persistence uncertainty counts as unresolved`() throws {
        // The clause's title says UNRESOLVED evidence, not FAULTED evidence,
        // and "the disk could not promise this survived" is precisely
        // unresolved. Held rather than reclaimed.
        let root = try root([("d_000", 400, Self.uncertain), ("d_001", 400, Self.clean)])
        defer { try? FileManager.default.removeItem(at: root) }

        _ = SealedOutputQuota.reclaim(under: root, ceiling: 500)

        #expect(FileManager.default.fileExists(
            atPath: root.appendingPathComponent("d_000/output/g_1").path))
    }

    // MARK: The two absences, which answer OPPOSITELY

    @Test func `a record cowork cannot decode is held`() throws {
        // Deleting on the strength of not understanding a file is exactly
        // backwards, and a record that will not decode is itself an unresolved
        // persistence problem.
        let root = try root([("d_000", 400, "{ this is not json")])
        defer { try? FileManager.default.removeItem(at: root) }

        _ = SealedOutputQuota.reclaim(under: root, ceiling: 1)

        #expect(present(root) == ["g_1"], "an unreadable record's transcript survives")
    }

    @Test func `output with no record at all is still reclaimable`() throws {
        // The opposite answer, and it has to be: output referenced by no record
        // is not evidence OF anything, and holding it for ever would make the
        // ceiling unenforceable against junk.
        let root = try root([("d_000", 400, nil)])
        defer { try? FileManager.default.removeItem(at: root) }

        _ = SealedOutputQuota.reclaim(under: root, ceiling: 1)

        #expect(present(root).isEmpty, "orphaned output is not protected evidence")
    }

    // MARK: The other door into the same room

    @Test func `the age sweep holds the same records the quota does`() throws {
        // Two sweeps delete for two reasons and both must obey the one clause.
        // Fixing only the quota would leave the same transcript reachable by
        // the other route, which is the failure mode this test exists for.
        let long = 60 * 60 * 24 * 30
        let root = try root([("d_000", 400, Self.faulted), ("d_001", 400, Self.clean)])
        defer { try? FileManager.default.removeItem(at: root) }
        let faulted = SealedOutputQuota.occupants(under: root)
            .first { $0.file.path.contains("d_000") }

        #expect(try #require(faulted).holdsUnresolvedEvidence, """
        the fixture's faulted dispatch is not being read as unresolved, so the age assertion \
        below would pass for the wrong reason.
        """)
        SealedTranscriptAge.expire(under: root, olderThan: 1,
                                   now: Int(Date().timeIntervalSince1970) + long)

        #expect(FileManager.default.fileExists(
            atPath: root.appendingPathComponent("d_000/output/g_1").path), """
        the age sweep deleted a faulted record's transcript. The quota holds it for ADR 020 \
        clause 12; age is the second door into the same room.
        """)
    }
}
