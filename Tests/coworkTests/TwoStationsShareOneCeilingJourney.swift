//: @use-case:dispatch.purge.two_stations_never_credit_the_same_bytes_twice
import Foundation
import Testing

/// The journey for `dispatch.purge.two_stations_never_credit_the_same_bytes_twice`.
///
/// One records root is one trust domain, and it is also one disk. Two MCP hosts
/// on a machine means two cowork processes over the same `~/.cowork`, and
/// nothing about the sealed ceiling is per-process:
///
/// ```
///   station A                station B
///      │ reads usage: 240K      │ reads usage: 240K
///      │ ceiling 256K           │ ceiling 256K
///      │ frees 80K ─┐           │ frees 80K ─┐
///      │            └── the SAME 80K ────────┘
///      ▼                        ▼
///   admits 80K more          admits 80K more
///                 disk holds 320K
/// ```
///
/// Each is individually correct and the machine is over its ceiling, which is
/// the failure round 3 named against a per-dispatch lease and round 5 answered
/// with a root-wide claim held across the whole check-purge-write-commit. Two
/// real OS processes are the only way to see it: a single-process test shares
/// whatever in-memory bookkeeping the build happens to have.
@Suite
struct TwoStationsShareOneCeilingJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    /// What two stations came back with, shared across the threads running
    /// them. A class rather than captured vars, for the reason `StdioClient`'s
    /// reader box is one: two OS processes need two threads, and a journey must
    /// never fail for a reason about its own bookkeeping.
    private final class Gathered: @unchecked Sendable {
        private let lock = NSLock()
        private var identifiers: [String] = []
        private var failure: (any Error)?

        func add(_ ran: [String]) { lock.withLock { identifiers += ran } }
        func fault(_ error: any Error) { lock.withLock { failure = failure ?? error } }
        func taken() throws -> [String] {
            try lock.withLock {
                if let failure { throw failure }
                return identifiers
            }
        }
    }

    /// Both stations at once, each running its own dispatches to completion.
    private func bothAtOnce(_ backend: String, each runs: Int,
                            in environment: [String: String]) throws -> [String] {
        let gathered = Gathered()
        let group = DispatchGroup()
        for station in ["station-a", "station-b"] {
            DispatchQueue.global().async(group: group) {
                do {
                    gathered.add(try ranInOrder(runs, to: backend, in: environment,
                                                labelled: "\(station) filling the shared ceiling"))
                } catch {
                    gathered.fault(error)
                }
            }
        }
        group.wait()
        return try gathered.taken()
    }

    @Test func `two processes over one root enforce one ceiling between them`() throws {
        #expect(canaryIsAbsent)
        // Six generations of about 77,000 bytes between them, against a ceiling
        // with room for three.
        let ceiling = 262_144
        let environment = try stage.configured(
            stage.backend("shared", running: try stage.script("shared", noisyWorker(lines: 1200)))
                + sealedCeiling(ceiling))

        let identifiers = try bothAtOnce("shared", each: 3, in: environment)
        #expect(identifiers.count == 6, "both stations must have run: \(identifiers)")

        let onDisk = sealedBytesOnDisk(under: records)
        #expect(onDisk <= ceiling, """
        two stations sharing one root left \(onDisk) bytes against a ceiling of \(ceiling). a \
        ceiling each is not a ceiling:
        \(sealedBytesBreakdown(under: records))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `no dispatch answers out of step with what is on the disk`() throws {
        // The other half of the same race, and the half a caller feels. Two
        // purges selecting overlapping generations produce records that disagree
        // with the filesystem in both directions: a record still promising bytes
        // the other station removed, and a record reporting a loss while its
        // generation is sitting there.
        let ceiling = 262_144
        let environment = try stage.configured(
            stage.backend("agreed", running: try stage.script("agreed", noisyWorker(lines: 1200)))
                + sealedCeiling(ceiling))

        let identifiers = try bothAtOnce("agreed", each: 3, in: environment)
        for id in identifiers {
            let page = try outputPage(from: environment, id: id, source: "stdout")
            let present = hasGenerationOnDisk(id, under: records)
            if page.state == "available" {
                #expect(present, """
                \(id) served a page from a generation that is not on the disk. one station \
                credited itself for bytes the other had already taken: \(page.summary)
                """)
            }
            if page.state == "purged" {
                #expect(!present, """
                \(id) reports its generation deleted while the file is still there — the \
                ceiling was credited for space nothing gave back: \(page.summary)
                """)
            }
        }
    }
}
//: @use-case:end dispatch.purge.two_stations_never_credit_the_same_bytes_twice
