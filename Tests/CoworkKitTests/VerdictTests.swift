import CoworkKit
import Foundation
import Testing

/// The rule that turns how a worker ended into what cowork says happened.
///
/// This is the product. Everything else carries bytes; this decides what they
/// meant. It is a pure rule with no I/O, in the core rather than inside a
/// backend, because a decision left inside an I/O path can only be checked by
/// performing one — and a performed journey cannot stage every ending a worker
/// might have.
@Suite
struct VerdictTests {

    // An ENDING, not a run. The verdict rule is defined over what the process
    // did, and this fixture cannot hand it a byte even by accident — which is
    // the whole of obligation 1 expressed as a type rather than a promise.
    private func ran(_ exitStatus: Int32, killed: Bool = false) -> ProcessEndingEvidence {
        ProcessEndingEvidence(exitStatus: exitStatus, terminatedBySignal: killed)
    }

    private func streamResult(_ line: String) throws -> VerifiedStreamJSONResult {
        try #require(StreamJSONResult.parsing(Data((line + "\n").utf8)))
    }

    // MARK: The exit-code rule — ADR 001 clause 3
    //
    // Each of these pins the WHOLE verdict rather than one field of it: a test
    // that checks a fragment leaves the rest free to be wrong.

    @Test func `zero succeeds`() {
        #expect(Verdict.of(ran(0)) == Verdict(state: .succeeded, strength: .exitCodeOnly))
    }

    @Test(arguments: [Int32(1), 2, 42, 126, 127, 255, -1])
    func `any non-zero status fails`(status: Int32) {
        #expect(Verdict.of(ran(status)) == Verdict(
            state: .failed,
            diagnostics: ["cli.exit", "exit=\(status)"],
            strength: .exitCodeOnly))
    }

    @Test func `a failure names the status it saw`() {
        let verdict = Verdict.of(ran(42))

        #expect(verdict.diagnostics == ["cli.exit", "exit=42"],
                "the caller gets the measurement, not an interpretation of it")
    }

    @Test func `a success carries no diagnostic`() {
        #expect(Verdict.of(ran(0)).diagnostics.isEmpty)
    }

    // MARK: Saying how much the verdict is worth — ADR 001 clauses 3 and 5

    @Test(arguments: [
        ProcessEndingEvidence(exitStatus: 0),
        ProcessEndingEvidence(exitStatus: 1),
        ProcessEndingEvidence(exitStatus: 9, terminatedBySignal: true),
    ])
    func `an exit-code verdict says that is all it is`(run: ProcessEndingEvidence) {
        // ADR 001 clause 3: an exit-code row may map zero to succeeded, but the
        // record must say that is what it did rather than implying the worker
        // declared anything. Every ending, including a killed one.
        #expect(Verdict.of(run).strength == .exitCodeOnly)
    }

    @Test func `succeeding never claims the work was done well`() {
        let verdict = Verdict.of(ran(0))

        #expect(verdict.state == .succeeded)
        #expect(verdict.strength != .declared,
                "nothing here observed the worker's own account of itself")
    }

    // MARK: A worker that was killed did not decide anything

    @Test func `a worker killed by a signal fails, and says it was killed`() {
        // The number IS the signal for a killed worker, so reporting it as
        // `exit=` would name a measurement cowork never took.
        #expect(Verdict.of(ran(15, killed: true)) == Verdict(
            state: .failed,
            diagnostics: ["cli.signal", "signal=15"],
            strength: .exitCodeOnly))
    }

    @Test func `a worker killed while exiting zero still fails`() {
        // A signal-killed worker whose status happens to read zero did not
        // finish; reporting success from the number alone would be a lie the
        // caller cannot check.
        #expect(Verdict.of(ran(0, killed: true)) == Verdict(
            state: .failed,
            diagnostics: ["cli.signal", "signal=0"],
            strength: .exitCodeOnly))
    }

    // MARK: What this rule deliberately cannot see

    @Test func `a worker cowork stopped at its deadline is timed out, not merely failed`() {
        // ADR 019 clause 11 — the diagnostic names the measurement. A worker
        // cowork killed on a ceiling reports `signal=9` if nothing tells the
        // rule why, which reads as the worker having been killed by something
        // and says nothing about the deadline that did it. The caller needs the
        // difference: a failure is the work's, a deadline is cowork's.
        // The old spelling of this fixture handed the rule a transcript
        // reading "half an answer". It could not influence the verdict then
        // either — but it could be READ as though it might, and now the type
        // will not carry it at all.
        let verdict = Verdict.of(ProcessEndingEvidence(
            exitStatus: 9, terminatedBySignal: true, reachedDeadline: true))

        #expect(verdict.state == .timedOut)
        #expect(verdict.diagnostics.first == "deadline", "the cause leads")
        #expect(!verdict.diagnostics.contains("cli.signal"),
                "the signal was cowork's own doing, so reporting it as the ending would name the wrong cause")
        // But it is still kept: an observation dropped to keep the summary
        // tidy is an observation the caller cannot get back.
        #expect(verdict.diagnostics.contains("signal=9"))
    }

    // MARK: declared stream result — pinned result contract

    @Test func `a declared success with exit zero succeeds at declared strength`() throws {
        let declared = try streamResult(#"{"type":"result","subtype":"success","is_error":false,"result":"banana"}"#)

        #expect(Verdict.of(ran(0), streamResult: declared) == Verdict(
            state: .succeeded, strength: .declared))
    }

    @Test func `a declared error while exiting zero is failed`() throws {
        let declared = try streamResult(#"{"type":"result","subtype":"error_max_budget_usd","is_error":true,"errors":["budget"]}"#)

        #expect(Verdict.of(ran(0), streamResult: declared) == Verdict(
            state: .failed, strength: .declared))
    }

    @Test func `a declared success cannot hide a nonzero exit`() throws {
        let declared = try streamResult(#"{"type":"result","subtype":"success","is_error":false,"result":"banana"}"#)
        let verdict = Verdict.of(ran(7), streamResult: declared)

        #expect(verdict.state == .failed)
        #expect(verdict.strength == .declared)
        #expect(verdict.diagnostics.contains(where: { $0.contains("contradiction") }))
    }

    @Test func `no stream result keeps the exit-code verdict and names the absence`() {
        let zero = Verdict.of(ran(0), streamResult: Optional<VerifiedStreamJSONResult>.none)
        let nonzero = Verdict.of(ran(4), streamResult: Optional<VerifiedStreamJSONResult>.none)

        #expect(zero == Verdict(state: .succeeded,
                                diagnostics: ["stream.result.absent"],
                                strength: .exitCodeOnly))
        #expect(nonzero == Verdict(state: .failed,
                                   diagnostics: ["cli.exit", "exit=4", "stream.result.absent"],
                                   strength: .exitCodeOnly))
    }

    @Test func `deadline outranks a result declared before the worker hung`() throws {
        let declared = try streamResult(#"{"type":"result","subtype":"success","is_error":false,"result":"banana"}"#)
        let ending = ProcessEndingEvidence(exitStatus: 9, terminatedBySignal: true,
                                            reachedDeadline: true)

        #expect(Verdict.of(ending, streamResult: declared).state == .timedOut)
    }
}
