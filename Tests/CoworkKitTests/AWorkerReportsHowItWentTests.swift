@testable import CoworkKit
import Foundation
import Testing

/// WHAT A WORKER SAYS WHEN IT IS DONE, and what cowork does with it.
///
/// The declaration channel could only ever carry a worker that STOPPED SHORT —
/// `needs_input` or `blocked`, both meaning "I did not finish". A worker that
/// finished had no way to say so, no way to say how it went, and no way at all
/// to say what it produced. A parent got a state, a verdict and a wall of
/// transcript, and had to read prose to learn what was made.
///
/// So the vocabulary gains two members and the statement gains a list. Three
/// rules hold the whole of it together and each is pinned below:
///
/// ```
///   the CLAIM is recorded, the ENDING is still cowork's
///       a worker cannot end its own dispatch by saying it has (ADR 018 c4/c5)
///   a declared success cannot hide a nonzero exit
///       two witnesses disagreeing is named, never quietly resolved
///   the words are BOUNDED, and a statement past a bound is refused BY NAME
///       never truncated, because a truncated deliverable reads as a real one
/// ```
@Suite
struct AWorkerReportsHowItWentTests {
    private let directory: URL
    private let secret = "the-supervisor's-secret"

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("finish-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func channel() -> DeclarationChannel {
        DeclarationChannel(directory: directory, token: secret)
    }

    private func statement(_ stop: WorkerDeclaration.Stop, reason: String = "the work is done",
                           question: String? = nil,
                           deliverables: [WorkerDeclaration.Deliverable] = [])
        -> WorkerDeclaration {
        WorkerDeclaration(stop: stop, reason: reason, question: question,
                          deliverables: deliverables, token: secret)
    }

    // MARK: The vocabulary a worker may end in

    @Test(arguments: WorkerDeclaration.Stop.allCases)
    func `every ending a worker may claim survives the crossing`(
        stop: WorkerDeclaration.Stop) throws {
        // `needs_input` is the one that carries a question, and it is required
        // rather than decorative — see WorkerDeclarationTests.
        try channel().declare(statement(stop, question: "which one?"), token: secret)

        guard case let .declared(read) = channel().read() else {
            Issue.record("a well-formed \(stop.rawValue) was not read back"); return
        }
        #expect(read.stop == stop)
    }

    @Test func `a worker that finished says so, and cowork reads a success it did not infer`()
        throws {
        try channel().declare(statement(.succeeded, reason: "wrote the parser and its tests"),
                              token: secret)

        guard case let .declared(read) = channel().read() else {
            Issue.record("a declared success was not read back"); return
        }
        #expect(read.stop == .succeeded)
        #expect(read.reason == "wrote the parser and its tests")
    }

    // MARK: What it produced

    @Test func `deliverables cross whole, in the order the worker named them`() throws {
        try channel().declare(
            statement(.succeeded,
                      deliverables: [.init(name: "Sources/Parser.swift", detail: "the parser"),
                                     .init(name: "branch parse-it", detail: "pushed")]),
            token: secret)

        guard case let .declared(read) = channel().read() else {
            Issue.record("a declaration carrying deliverables was not read back"); return
        }
        #expect(read.deliverables.map(\.name) == ["Sources/Parser.swift", "branch parse-it"])
        #expect(read.deliverables.map(\.detail) == ["the parser", "pushed"])
    }

    @Test func `a worker that produced nothing says so, and that is a real answer`() throws {
        try channel().declare(statement(.failed, reason: "the approach does not work"),
                              token: secret)

        guard case let .declared(read) = channel().read() else {
            Issue.record("a declaration with no deliverables was not read back"); return
        }
        #expect(read.deliverables.isEmpty)
    }

    @Test func `a statement written before deliverables existed reads as having none`() throws {
        // Every declaration ever written by a worker following the old
        // convention. Absent is HISTORY here and never damage: the field did
        // not exist, so no statement could have carried it.
        try #"""
        {"stop": "blocked", "reason": "no credential", "token": "the-supervisor's-secret"}
        """#.write(to: channel().file, atomically: true, encoding: .utf8)

        guard case let .declared(read) = channel().read() else {
            Issue.record("a pre-deliverables statement was refused"); return
        }
        #expect(read.deliverables.isEmpty)
    }

    // MARK: The bounds, refused BY NAME rather than truncated

    @Test func `more deliverables than the bound is refused, and nothing is written`() throws {
        let tooMany = (0...DeclarationChannel.maximumDeliverables).map {
            WorkerDeclaration.Deliverable(name: "thing \($0)", detail: "one of very many")
        }
        #expect(throws: DeclarationChannel.DeclineToDeclare.self) {
            try channel().declare(statement(.succeeded, deliverables: tooMany), token: secret)
        }
        // A refusal that still wrote would put an unbounded list into this
        // dispatch's record, and the worker would have been told it failed.
        #expect(channel().read() == .none)
    }

    @Test func `a deliverable past the field bound is refused rather than trimmed`() throws {
        let vast = String(repeating: "x", count: DeclarationChannel.maximumFieldBytes + 1)
        #expect(throws: DeclarationChannel.DeclineToDeclare.self) {
            try channel().declare(
                statement(.succeeded, deliverables: [.init(name: vast, detail: "huge")]),
                token: secret)
        }
        #expect(channel().read() == .none)
    }

    @Test func `a deliverable with no name is refused, because a name is what it is`() throws {
        #expect(throws: DeclarationChannel.DeclineToDeclare.self) {
            try channel().declare(
                statement(.succeeded, deliverables: [.init(name: "", detail: "something")]),
                token: secret)
        }
    }

    /// The RAW route past the tool. A worker may still write `declaration.json`
    /// itself — the older journey does exactly that — so the bounds cannot live
    /// only where the tool validates. Refused by the same names on the way out.
    @Test(arguments: [
        (#"[{"name":"a","detail":"b"},{"name":"","detail":"d"}]"#, "unnamed"),
    ])
    func `a hand-written statement meets the same bounds`(payload: String,
                                                          expected: String) throws {
        try #"""
        {"stop": "succeeded", "reason": "done", "deliverables": \#(payload),
         "token": "the-supervisor's-secret"}
        """#.write(to: channel().file, atomically: true, encoding: .utf8)

        guard case let .refused(why) = channel().read() else {
            Issue.record("a statement past a bound was accepted"); return
        }
        #expect(why.contains(expected))
    }

    @Test func `a hand-written statement with too many deliverables is refused by name`() throws {
        let many = (0...DeclarationChannel.maximumDeliverables)
            .map { #"{"name":"n\#($0)","detail":"d"}"# }
            .joined(separator: ",")
        try #"""
        {"stop": "succeeded", "reason": "done", "deliverables": [\#(many)],
         "token": "the-supervisor's-secret"}
        """#.write(to: channel().file, atomically: true, encoding: .utf8)

        guard case let .refused(why) = channel().read() else {
            Issue.record("an unbounded list was accepted"); return
        }
        #expect(why == "declare.too-many-deliverables")
    }

    // MARK: One statement per dispatch, and one only

    @Test func `a second finish is refused by name, and the first still stands`() throws {
        try channel().declare(statement(.succeeded, reason: "the first word"), token: secret)
        #expect(throws: DeclarationChannel.DeclineToDeclare.alreadyDeclared) {
            try channel().declare(statement(.failed, reason: "no, the second"), token: secret)
        }
        guard case let .declared(read) = channel().read() else {
            Issue.record("the first statement did not survive"); return
        }
        #expect(read.reason == "the first word", "an ending is not revised by its own author")
    }

    @Test func `a statement sealed with a guessed secret is refused and writes nothing`() throws {
        #expect(throws: DeclarationChannel.DeclineToDeclare.notOurs) {
            try channel().declare(
                WorkerDeclaration(stop: .succeeded, reason: "I speak for another dispatch",
                                  question: nil, deliverables: [], token: secret),
                token: "somebody-else's-secret")
        }
        #expect(channel().read() == .none)
    }
}

/// WHAT A DECLARED ENDING AMOUNTS TO, weighed against how the process stopped.
///
/// The rule that makes `finish` safe to offer at all: a worker RECORDS a claim
/// and cowork still settles. So a declared `succeeded` is weighed against the
/// exit status rather than believed over it, exactly as a `stream_json_result`
/// object already is — two witnesses disagreeing is named, never resolved
/// quietly in the worker's favour.
@Suite
struct ADeclaredEndingIsWeighedTests {
    private func verified(_ stop: WorkerDeclaration.Stop, reason: String = "done",
                          question: String? = nil) throws -> VerifiedWorkerDeclaration {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("weighed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let channel = DeclarationChannel(directory: directory, token: "secret")
        try channel.declare(WorkerDeclaration(stop: stop, reason: reason, question: question,
                                              deliverables: [], token: "secret"),
                            token: "secret")
        guard case let .declared(read) = channel.read() else {
            throw DeclarationChannel.DeclineToDeclare.unwritable("the statement did not read back")
        }
        return read
    }

    private func ending(_ status: Int32, signalled: Bool = false,
                        reachedDeadline: Bool = false) -> ProcessEndingEvidence {
        ProcessEndingEvidence(exitStatus: status, terminatedBySignal: signalled,
                              reachedDeadline: reachedDeadline)
    }

    @Test func `a declared success with a clean exit is a success worth more than the exit code`()
        throws {
        let verdict = Verdict.of(ending(0), declaring: try verified(.succeeded))
        #expect(verdict.state == .succeeded)
        #expect(verdict.strength == .declared, "the worker said so, in a protocol cowork reads")
        #expect(verdict.diagnostics.contains("declared.succeeded"))
    }

    @Test func `a declared success cannot hide a nonzero exit`() throws {
        // The two witnesses disagree. Neither is picked quietly: the state is
        // the worse of the two and the contradiction is NAMED, exactly as the
        // stream-json rule already does it.
        let verdict = Verdict.of(ending(3), declaring: try verified(.succeeded))
        #expect(verdict.state == .failed)
        #expect(verdict.diagnostics.contains("declare.contradiction"))
        #expect(verdict.diagnostics.contains("exit=3"))
    }

    @Test func `a declared failure is a failure even where the process exited zero`() throws {
        let verdict = Verdict.of(ending(0), declaring: try verified(.failed, reason: "no route"))
        #expect(verdict.state == .failed)
        #expect(verdict.strength == .declared)
        #expect(verdict.diagnostics.contains("reason=no route"))
    }

    @Test func `a declared ending never overturns a ceiling the worker then ran into`() throws {
        // ADR 026 clause 8. A worker that reported a tidy success and then hung
        // past its ceiling was still stopped by cowork.
        let verdict = Verdict.of(ending(9, signalled: true, reachedDeadline: true),
                                 declaring: try verified(.succeeded))
        #expect(verdict.state == .timedOut)
    }

    @Test func `the two early stops still beat the exit code outright`() throws {
        let asked = Verdict.of(ending(0), declaring: try verified(.needsInput,
                                                                  question: "which one?"))
        #expect(asked.state == .needsInput)
        let stuck = Verdict.of(ending(0), declaring: try verified(.blocked))
        #expect(stuck.state == .blocked)
    }
}
