@testable import CoworkKit
import Foundation
import Testing

/// What a worker is allowed to say about why it stopped, and what cowork does
/// with a statement it cannot trust.
///
/// The rules here are the whole of ADR 026 clause 2: a declared state is never
/// an inferred one. Nothing in this file reads prose, and no natural-language
/// marker is recognised — a worker that writes "I need input" into its output
/// has said nothing cowork will act on.
@Suite
struct WorkerDeclarationTests {
    private let directory: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("declare-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func channel() -> DeclarationChannel {
        DeclarationChannel(directory: directory, token: "the-supervisor's-secret")
    }

    private func write(_ json: String) throws {
        try json.write(to: channel().file, atomically: true, encoding: .utf8)
    }

    // MARK: What a worker may say

    @Test func `a worker that needs a decision says so, and asks its question`() throws {
        try write("""
        {"stop": "needs_input", "reason": "two schemas both fit",
         "question": "which of the two should I take?",
         "token": "the-supervisor's-secret"}
        """)

        guard case let .declared(declaration) = channel().read() else {
            Issue.record("a well-formed declaration was not read"); return
        }
        #expect(declaration.stop == .needsInput)
        #expect(declaration.question == "which of the two should I take?")
    }

    @Test func `a worker that lacks a grant says so, and needs no question`() throws {
        try write("""
        {"stop": "blocked", "reason": "no credential for the registry",
         "token": "the-supervisor's-secret"}
        """)

        guard case let .declared(declaration) = channel().read() else {
            Issue.record("a well-formed declaration was not read"); return
        }
        #expect(declaration.stop == .blocked)
        #expect(declaration.reason == "no credential for the registry")
    }

    @Test func `needs_input without a question is refused, because it cannot be answered`() throws {
        // ADR 026 clause 7: needs_input is answerable by continuation. One with
        // no question is a dead end wearing the name of a live one.
        try write("""
        {"stop": "needs_input", "reason": "stuck", "token": "the-supervisor's-secret"}
        """)

        guard case let .refused(why) = channel().read() else {
            Issue.record("a needs_input with no question was accepted"); return
        }
        #expect(why.contains("question"))
    }

    // MARK: What a worker may not do

    @Test func `a declaration sealed with another secret is refused, never adopted`() throws {
        // The containment, not a formality. Every worker on the machine runs as
        // the same user and the temp directory is listable, so the 0700 mode
        // does not stop a SIBLING dispatch writing here — and role fan-out makes
        // siblings routine. The secret is what makes this channel one dispatch
        // wide.
        try write("""
        {"stop": "blocked", "reason": "I speak for another dispatch",
         "token": "not-the-supervisor's-secret"}
        """)

        guard case let .refused(why) = channel().read() else {
            Issue.record("a declaration from elsewhere was adopted"); return
        }
        #expect(why.contains("token"))
    }

    @Test func `a declaration cowork cannot parse is reported, never quietly dropped`() throws {
        // ADR 026 clause 9. Degrading to "no declaration" would report a broken
        // channel as a worker that simply did not use it — and the run whose
        // channel broke is exactly the run that needed it.
        try write("{ this is not json")

        guard case .refused = channel().read() else {
            Issue.record("an unreadable declaration was treated as an absent one"); return
        }
    }

    @Test func `no declaration is not a refusal`() {
        // Most runs. Clause 2: absent a declaration, the exit code decides, and
        // nothing here should make that look like a fault.
        #expect(channel().read() == .none)
    }

    // MARK: What it means for the ending

    @Test func `a declared ending is worth more than a guessed one`() throws {
        // ADR 001 clause 3. A caller is entitled to know a needs_input came from
        // the worker saying so, not from cowork reading tea leaves — which is
        // the whole reason these two states exist.
        try write("""
        {"stop": "blocked", "reason": "no credential", "token": "the-supervisor's-secret"}
        """)
        guard case let .declared(declaration) = channel().read() else {
            Issue.record("not read"); return
        }

        let verdict = Verdict.of(ProcessEndingEvidence(exitStatus: 0), declaring: declaration)

        #expect(verdict.state == .blocked)
        #expect(verdict.strength == .declared)
        #expect(verdict.diagnostics.contains("declared.blocked"))
    }

    @Test func `a clean exit with no declaration still just succeeded`() {
        // The rule that keeps the other two honest: cowork does not go looking
        // for a reason to use a richer word.
        let verdict = Verdict.of(ProcessEndingEvidence(exitStatus: 0), declaring: nil)

        #expect(verdict.state == .succeeded)
        #expect(verdict.strength == .exitCodeOnly)
    }

    @Test func `a declaration does not overturn a deadline already reached`() throws {
        // ADR 026 clause 8: a declaration is one claimant among several, and it
        // never overrides a claim already committed. A worker that declared and
        // then hung past its ceiling was still stopped by cowork, and reporting
        // that as its own tidy question would hide the fact that it wedged.
        try write("""
        {"stop": "needs_input", "reason": "asking", "question": "well?",
         "token": "the-supervisor's-secret"}
        """)
        guard case let .declared(declaration) = channel().read() else {
            Issue.record("not read"); return
        }

        let verdict = Verdict.of(
            ProcessEndingEvidence(exitStatus: 9, terminatedBySignal: true, reachedDeadline: true),
            declaring: declaration)

        #expect(verdict.state == .timedOut)
    }

    // MARK: What the worker is told

    @Test func `the worker is handed four paths and a secret, never a dispatch identity`() {
        // There is no identifier here for a worker to edit, so there is no
        // sibling it could declare for. The store root never travels either — a
        // worker that could reach it could rewrite any dispatch's record.
        let offered = channel().environment

        #expect(offered["COWORK_DECLARE_PATH"] == channel().file.path)
        // WHERE IT SPEAKS WITHOUT STOPPING, added 2026-09-04. It is a second
        // path in the same directory under the same secret, so it widens what a
        // worker can SAY and not what it can reach: the identity argument above
        // is untouched by it.
        #expect(offered["COWORK_MESSAGE_PATH"] == channel().messageFile.path)
        // AND THE TWO HALVES OF STOPPING TO ASK, added 2026-09-04 beside them.
        // `ask_parent` needs somewhere to put the question and somewhere to
        // watch for the answer, and they are separate paths rather than one
        // directory the worker walks, on this set's own rule: a worker is handed
        // the exact paths it may use and never a place to look around in.
        //
        // NEITHER IS AN IDENTITY. Both are file paths inside a directory made
        // for one dispatch, exactly like the two above, so nothing here has
        // gained a name a worker could edit into a sibling's.
        #expect(offered["COWORK_ASK_PATH"] == channel().journal.questionFile.path)
        #expect(offered["COWORK_ANSWER_PATH"] == channel().journal.answerFile.path)
        #expect(offered["COWORK_DECLARE_TOKEN"] == "the-supervisor's-secret")
        // One secret for every channel, deliberately: a second token would be a
        // second thing to leak and a second thing to check, for one trust
        // question that is already answered.
        #expect(offered.count == 5, "exactly what the channel is, and nothing else")
    }
}
