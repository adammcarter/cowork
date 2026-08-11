@testable import CoworkKit
import Darwin
import Foundation
import Testing

/// The survey of ADR 022 clauses 7, 8, 10 and 11: scan, identity-check,
/// signal, rescan FRESH, verdict.
///
/// Every dangerous thing here is either a refusal or an ordering. The union —
/// mark, ledger, group — decides who is ours; the identity check decides who
/// may be signalled; the fresh rescan decides what `clean` may rest on. Each
/// is pinned against the recording seam, because against the real process
/// table none of them is stageable: a pid born between two scans, a recycled
/// start time, and a zombie leader are all things the kernel does on its own
/// schedule, which is to say never during a test.
///
/// Nothing in this suite touches a real process. Every pid is minted by the
/// fake, so there is nothing to kill and nothing to leak.
@Suite
struct ContainmentVerifierTests {
    /// The dispatch whose survey is under test, minted fresh so no two
    /// concurrently running tests can ever mean each other's workers.
    private let dispatch = DispatchID(value: "d_\(UUID().uuidString)")
    /// The group this dispatch's worker led.
    private let group: pid_t = 700

    private func verifier(_ discovery: RecordingProcessDiscovery,
                          ledger: [SpawnLedgerEntry] = []) -> ContainmentVerifier {
        ContainmentVerifier(discovery: discovery, dispatch: dispatch,
                            group: group, ledger: ledger)
    }

    // MARK: The verdicts, earned

    @Test func `a survey that finds nothing of ours settles clean`() async {
        // The happy path, and the reason the whole feature exists: `clean` is
        // finally a word cowork can earn. A stranger in the table keeps the
        // test honest — an empty world would also pass a survey that cannot
        // tell ours from anybody's.
        let discovery = RecordingProcessDiscovery()
        discovery.add(pid: 901, mark: .unmarked, group: 555)

        let verdict = await verifier(discovery).survey()

        #expect(verdict == .clean)
        #expect(!discovery.wasSignalled(901), "a stranger is not cowork's to touch")
        #expect(discovery.scans > 0, "clean was earned by looking, not by never asking")
    }

    @Test func `a marked survivor is identity-checked, killed, and the settle is clean`() async {
        // The whole sequence, positively. A bare "it ended clean" is satisfied
        // by an implementation that never signals; the claim is that the
        // escapee was FOUND by its mark, verified, and removed.
        let discovery = RecordingProcessDiscovery()
        discovery.add(pid: 902, mark: .marked(dispatch), group: 556)

        let verdict = await verifier(discovery).survey()

        #expect(verdict == .clean)
        #expect(discovery.wasSignalled(902), "the escapee was actually removed")
        #expect(discovery.identityWasCheckedBeforeSignalling(902),
                "no recorded number is signalled before its identity is verified (ADR 022 clause 8)")
    }

    @Test func `a survivor that shrugs the kill off is a fault, inside a bound`() async {
        // ADR 022 clause 10: an identified process that remains alive is
        // `fault`. And the conclusion arrives — the rescan retry is bounded,
        // so a survivor cannot hold the guardian's conclude open for ever.
        let discovery = RecordingProcessDiscovery()
        discovery.add(pid: 903, mark: .marked(dispatch), group: 557, diesWhenSignalled: false)

        let started = ContinuousClock.now
        let verdict = await verifier(discovery).survey()

        #expect(verdict == .fault)
        #expect(ContinuousClock.now - started < .seconds(2),
                "the retry is bounded — roughly 100ms of rescans, not a vigil")
    }

    @Test func `kill latency inside the bound still earns clean`() async {
        // kill-to-ESRCH latency is unmeasured, which is exactly why the rescan
        // retries: a survivor that is gone on a LATER pass within the bound is
        // a kill that worked, not a fault.
        let discovery = RecordingProcessDiscovery()
        discovery.add(pid: 904, mark: .marked(dispatch), group: 558,
                      diesWhenSignalled: true, scansOfKillLatency: 1)

        let verdict = await verifier(discovery).survey()

        #expect(verdict == .clean)
        #expect(discovery.wasSignalled(904))
    }

    @Test func `a discovery that cannot scan is a fault, never clean`() async {
        // "A required containment action failed" (ADR 022 clause 10). A survey
        // that could not look must not report that looking found nothing.
        let discovery = RecordingProcessDiscovery()
        discovery.willFailToScan()

        let verdict = await verifier(discovery).survey()

        #expect(verdict == .fault)
    }

    // MARK: The union — each mechanism finds what the others miss

    @Test func `a ledger pid with its recorded start time is found without mark or group`() async {
        // The ledger's own catch: a helper that scrubbed its environment AND
        // left the group is invisible to the other two mechanisms, and the
        // (pid, start_time) pair recorded at spawn is what still names it.
        let discovery = RecordingProcessDiscovery()
        discovery.add(pid: 905, mark: .unreadable, group: 559,
                      startedAtSeconds: 4_242, microseconds: 17)
        let recorded = SpawnLedgerEntry(
            pid: 905, started: ProcessStartTime(seconds: 4_242, microseconds: 17))

        let verdict = await verifier(discovery, ledger: [recorded]).survey()

        #expect(verdict == .clean)
        #expect(discovery.wasSignalled(905), "the ledger is a live mechanism, not a memento")
        #expect(discovery.identityWasCheckedBeforeSignalling(905))
    }

    @Test func `a group member with no mark and no ledger entry is still found`() async {
        // The group's own catch: a fork the ledger never observed, started too
        // fast to mark-read, still sits in the dispatch's group — and the
        // group is cowork's to end.
        let discovery = RecordingProcessDiscovery()
        discovery.add(pid: 906, mark: .unreadable, group: group)

        let verdict = await verifier(discovery).survey()

        #expect(verdict == .clean)
        #expect(discovery.wasSignalled(906))
    }

    // MARK: The refusals — who is never signalled

    @Test(arguments: ["d_somebody-else", "d_", "prefix"])
    func `a mark that is not exactly this dispatch's id is left alone`(foreign: String) async {
        // R1, the unit half. The mark match is EXACT — a prefix, a truncation
        // or another dispatch's id is not this dispatch's worker, and killing
        // it would be the wrong-target kill the whole identity discipline
        // exists to prevent. The foreign ids include this id's own prefix
        // shapes, staged by suffixing.
        let discovery = RecordingProcessDiscovery()
        let foreignID = foreign == "prefix" ? DispatchID(value: dispatch.value + "-suffix")
                                            : DispatchID(value: foreign)
        discovery.add(pid: 907, mark: .marked(foreignID), group: 561,
                      diesWhenSignalled: false)

        let verdict = await verifier(discovery).survey()

        #expect(verdict == .clean, "somebody else's worker is not this survey's fault")
        #expect(!discovery.wasSignalled(907), "and it is never this survey's target")
    }

    @Test func `a ledger pid whose start time changed is a stranger, not a target`() async {
        // ADR 022 clause 8. The number was freed and reissued; the start time
        // is what says so. Signalling it anyway is the pid-reuse kill.
        let discovery = RecordingProcessDiscovery()
        discovery.add(pid: 908, mark: .unmarked, group: 562,
                      startedAtSeconds: 9_999, microseconds: 1)
        let stale = SpawnLedgerEntry(
            pid: 908, started: ProcessStartTime(seconds: 1_111, microseconds: 1))

        let verdict = await verifier(discovery, ledger: [stale]).survey()

        #expect(verdict == .clean, "the recorded process is gone, which is what clean means")
        #expect(!discovery.wasSignalled(908),
                "the number's new owner is not killed on the strength of the number")
    }

    @Test func `an unreadable stranger outside the group and ledger is not touched`() async {
        // ADR 022 clause 11, both halves. A scrubbed-environment process the
        // union cannot identify may remain invisible — the record claims
        // nothing about it — and suspicion is not identification, so it is
        // never signalled either.
        let discovery = RecordingProcessDiscovery()
        discovery.add(pid: 909, mark: .unreadable, group: 563, diesWhenSignalled: false)

        let verdict = await verifier(discovery).survey()

        #expect(verdict == .clean)
        #expect(!discovery.wasSignalled(909))
    }

    @Test func `an un-reaped leader reads gone, not alive`() async {
        // R6. The survey runs while the dispatch's own leader is a deliberate
        // zombie — the corpse is what reserves the group id. Liveness judged
        // by `kill(pid, 0)` reports that corpse alive and would false-fault
        // every dispatch cowork ever ends; the seam's contract is
        // `proc_pidinfo` semantics, where a corpse has no identity.
        let discovery = RecordingProcessDiscovery()
        discovery.addZombie(pid: group)   // the leader, un-reaped, in its own group

        let verdict = await verifier(discovery).survey()

        #expect(verdict == .clean, "a corpse is nobody's survivor")
        #expect(!discovery.wasSignalled(group), "and nobody signals a corpse")
    }

    // MARK: The rescan is fresh

    @Test func `a marked pid born between scans is never cleared by the stale list`() async {
        // R2, and the sharpest lie the verifier could tell: scan, kill, then
        // re-read the FIRST list and call the world clean — while a process
        // born in between carries this dispatch's own mark. The rescan must be
        // a fresh full scan, so the newcomer is seen and the verdict is fault
        // (it shrugs signals off, so killing it is not an out).
        let discovery = RecordingProcessDiscovery()
        discovery.add(pid: 910, mark: .marked(dispatch), group: 564)
        discovery.add(pid: 911, mark: .marked(dispatch), group: 565,
                      appearsAtScan: 2, diesWhenSignalled: false)

        let verdict = await verifier(discovery).survey()

        #expect(verdict == .fault,
                "the newcomer was on the fresh rescan, so clean was never available")
        #expect(discovery.scans >= 2, "one scan cannot justify any verdict about a rescan")
    }
}
