@testable import CoworkKit
import Foundation
import Testing

/// What a caller is TOLD about teardown. Two surfaces, one rule: stored facts
/// record only what happened, and the HOLD is derived at read time from facts
/// the record already carries — a provisioned, declared, terminal record with
/// no teardown fact is being held by something, and status names which.
///
/// Every teardown line is conditional on the dispatch having declared one, so
/// an ordinary record renders exactly as it always did — that conditionality
/// is itself pinned here, because it is what keeps the exact-grammar listing
/// pin (`EscapedListRenderingTests`) and every existing status pin unmoved.
@Suite
struct WorkspaceTeardownRenderingTests {
    private let stage: URL
    private let store: FileSystemDispatchRecords

    init() throws {
        stage = FileManager.default.temporaryDirectory
            .appendingPathComponent("teardown-rendering-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
        store = try FileSystemDispatchRecords(
            root: stage.appendingPathComponent("records", isDirectory: true))
    }

    /// A settled record over a declared dispatch, adjustable in the three
    /// facts the hold derivation reads.
    private func settledDeclared(
        state: DispatchState = .succeeded,
        containment: Containment = .clean,
        declared: Bool = true,
        fact: TeardownFact? = nil
    ) -> DispatchRecord {
        let id = DispatchID()
        let verdict: Verdict = state == .succeeded
            ? Verdict(state: .succeeded, strength: .exitCodeOnly)
            : Verdict(state: .failed, diagnostics: ["cli.exit", "exit=3"],
                      strength: .exitCodeOnly)
        var record = DispatchRecord(
            id: id, backend: "helper", task: "work",
            workspace: ResolvedWorkspace(path: "/tmp/rendered-\(id.value)",
                                         identity: FileIdentity(device: 1, inode: 2)),
            provisioned: true,
            teardown: declared ? TeardownDeclaration(argv: ["/usr/bin/true"]) : nil)
            .started()
            .settled(as: verdict,
                     with: RetainedOutput(standardOutput: Transcript(text: "done")))
            .settling(RetainedOutput(standardOutput: Transcript(text: "done")),
                      containment: containment, sawEOF: .yes)
        if let fact { record = record.notingTeardown(fact) }
        return record
    }

    private func statusLines(of record: DispatchRecord, ownedBy owner: Epoch? = nil,
                             readBy reader: Epoch? = nil) throws -> String {
        _ = try store.write(record, owner: owner)
        return try Status(records: store, owner: reader).of(record.id).rendered
    }

    private func listedRow(of record: DispatchRecord, ownedBy owner: Epoch? = nil,
                           readBy reader: Epoch? = nil) throws -> DispatchRow {
        _ = try store.write(record, owner: owner)
        let listing = Listing(records: store, owner: reader)
        var cursor: String?
        for _ in 0..<100 {
            let page = try listing.page(after: cursor)
            if let row = page.rows.first(where: { $0.id == record.id.value }) { return row }
            guard let next = page.nextCursor else { break }
            cursor = next
        }
        Issue.record("the row for \(record.id.value) never came back")
        throw DispatchRecordFault.cannotRead("row never listed")
    }

    // MARK: Status — the two-stage fact

    @Test func `status renders the two-stage fact as its own lines`() throws {
        let rendered = try statusLines(of: settledDeclared(
            fact: TeardownFact(
                hook: TeardownFact.Hook(exit: 7, deadlineExpired: false,
                                        diagnostics: "leftover lock"),
                reclaim: .removed)))

        #expect(rendered.contains("teardown-hook-exit: 7"),
                "stage one is the hook's own measurement, on a line of its own")
        #expect(rendered.contains("teardown-reclaim: removed"),
                "stage two is cowork's reclaim, never folded into the hook's story")
        #expect(rendered.contains("state: succeeded"),
                "a hook exiting 7 explains nothing about the worker's outcome")
    }

    @Test func `an already-gone directory reads neutrally, not as a failure`() throws {
        let rendered = try statusLines(of: settledDeclared(
            fact: TeardownFact(hook: TeardownFact.Hook(exit: 0, deadlineExpired: false,
                                                       diagnostics: ""),
                               reclaim: .alreadyAbsent)))

        #expect(rendered.contains("teardown-reclaim: already_absent"), """
            a hook like `git worktree remove` takes the directory with it; the reclaim \
            finding nothing left is that story ending well, and the line says exactly that
            """)
        #expect(!rendered.contains("teardown-reclaim: refused"),
                "the refusal vocabulary is not borrowed for a non-event")
    }

    @Test func `a deadline kill is rendered as the deadline's`() throws {
        let rendered = try statusLines(of: settledDeclared(
            fact: TeardownFact(hook: TeardownFact.Hook(exit: nil, deadlineExpired: true,
                                                       diagnostics: ""),
                               reclaim: .removed)))

        #expect(rendered.contains("teardown-hook: deadline-expired"),
                "a hook cowork killed at the bound is reported as the bound's, not as an exit")
    }

    // MARK: Status — a hook stage that produced no outcome

    @Test func `a hook that never started is not reported as a clean teardown`() throws {
        // The defect this pins: the fact carried a hook with no exit, no
        // deadline and a reason nothing rendered, so status said NOTHING about
        // stage one and the list row said `reclaimed`. The caller's cleanup
        // provably did not run, and every surface reported success.
        let fact = TeardownFact(
            hook: TeardownFact.Hook(exit: nil, deadlineExpired: false,
                                    diagnostics: "the hook could not be started: no such file",
                                    fault: .notStarted),
            reclaim: .removed)
        let rendered = try statusLines(of: settledDeclared(fact: fact))

        #expect(rendered.contains("teardown-hook: not-started"),
                "the fault is named, because a stage that reports nothing reads as one that ran")
        #expect(!rendered.contains("teardown-hook-exit"),
                "and no exit status is invented for a command that never produced one")

        let row = try listedRow(of: settledDeclared(fact: fact))
        #expect(!row.rendered.contains("teardown: reclaimed\n"), """
            the row's bounded word may not read as an unqualified success while the hook \
            stage faulted — the directory is gone, and the cleanup did not run
            """)
        #expect(row.rendered.contains("teardown: reclaimed (hook_fault)"),
                "so the word carries its qualifier, on the verdict row's own grammar")
    }

    @Test func `a hook killed by a signal is reported as signalled`() throws {
        let rendered = try statusLines(of: settledDeclared(fact: TeardownFact(
            hook: TeardownFact.Hook(exit: nil, deadlineExpired: false, diagnostics: "",
                                    fault: .signalled),
            reclaim: .removed)))

        #expect(rendered.contains("teardown-hook: signalled"),
                "a hook something else stopped answered nothing, and the line says which")
        #expect(!rendered.contains("teardown-hook: deadline-expired"),
                "and it is not attributed to cowork's own kill")
    }

    @Test func `a refused declaration holds the directory and the row says so`() throws {
        // The stored-declaration refusal: a fault with NO reclaim. The
        // directory is still there, so the row's word is the held one — never
        // absent, which would read as a dispatch that declared nothing.
        let fact = TeardownFact(
            hook: TeardownFact.Hook(exit: nil, diagnostics: "the stored teardown command "
                                        + "has no elements, so there is nothing to run",
                                    fault: .notStarted),
            reclaim: nil)

        #expect(try statusLines(of: settledDeclared(fact: fact))
            .contains("teardown-hook: not-started"))
        #expect(try listedRow(of: settledDeclared(fact: fact)).rendered
            .contains("teardown: held (hook_fault)"),
                "the directory is held, and the word says why it is not an ordinary hold")
    }

    @Test(arguments: [
        (why: "a fault", fact: TeardownFact(
            hook: TeardownFact.Hook(exit: nil, deadlineExpired: false,
                                    diagnostics: "the hook could not be started: ENOENT",
                                    fault: .notStarted),
            reclaim: .removed),
         expecting: "the hook could not be started: ENOENT"),
        (why: "a non-zero exit", fact: TeardownFact(
            hook: TeardownFact.Hook(exit: 7, deadlineExpired: false,
                                    diagnostics: "leftover lock in /x"),
            reclaim: .removed),
         expecting: "leftover lock in /x"),
    ])
    func `what the hook said is rendered wherever the hook stage did not end cleanly`(
        why: String, fact: TeardownFact, expecting: String
    ) throws {
        // The bounded diagnostics were captured, encoded and made durable, and
        // rendered NOWHERE — so a caller was handed a number and told to guess.
        let rendered = try statusLines(of: settledDeclared(fact: fact))

        #expect(rendered.contains("teardown-hook-diagnostics: \(expecting)"),
                "\(why): the number alone is not a report")
    }

    @Test func `hook diagnostics cannot forge a status line`() throws {
        // Somebody else's bytes on a `key: value` line, folded exactly as a
        // worker's declared reason is: a hook that writes a newline and a
        // plausible key must not be able to add a field to cowork's account.
        let rendered = try statusLines(of: settledDeclared(fact: TeardownFact(
            hook: TeardownFact.Hook(exit: 3,
                                    diagnostics: "boom\nteardown-reclaim: removed"),
            reclaim: nil)))

        #expect(!rendered.contains("\nteardown-reclaim: removed"),
                "the hook's own text can never become a line of cowork's")
        #expect(rendered.contains(#"teardown-hook-diagnostics: boom\nteardown-reclaim: removed"#),
                "it arrives folded and whole, injectively, on the `oneLine` grammar")
    }

    @Test func `a clean hook's chatter is not rendered as a diagnostic`() throws {
        let rendered = try statusLines(of: settledDeclared(fact: TeardownFact(
            hook: TeardownFact.Hook(exit: 0, diagnostics: "removed the worktree"),
            reclaim: .removed)))

        #expect(!rendered.contains("teardown-hook-diagnostics"),
                "a hook that did its job and said so is not reporting a problem")
    }

    // MARK: Status — the derived hold, by name

    @Test(arguments: [
        (Containment.fault, "containment_fault"),
        (Containment.unchecked, "containment_unchecked"),
    ])
    func `a suppressed teardown derives its hold from containment`(
        containment: Containment, held: String
    ) throws {
        let rendered = try statusLines(of: settledDeclared(containment: containment))

        #expect(rendered.contains("teardown-held-by: \(held)"), """
            suppression is visible: a declared, terminal, provisioned record with no \
            teardown fact is being held, and status derives WHICH gate held it — \
            \(held) — rather than leaving the caller to notice the directory on disk
            """)
    }

    @Test func `an ending outside the set derives its hold from the record`() throws {
        let rendered = try statusLines(of: settledDeclared(state: .failed))

        #expect(rendered.contains("teardown-held-by: ending_not_in_set"),
                "the recorded set is on the record, so the hold is derivable and said")
    }

    @Test func `a record the gates released but nothing ran reads decided-not-run`() throws {
        // The crash rule (ruled): there is NO resume, not even reclaim-only —
        // a follow-up may legitimately occupy the directory after a restart,
        // and re-running a caller argv is non-idempotent. So a declared,
        // terminal, clean, settled record with no fact and no hold is exactly
        // the crash window, and status says the decision rather than hiding
        // the gap: decided, not run, and it will not be run.
        let rendered = try statusLines(of: settledDeclared())

        #expect(rendered.contains("teardown: decided-not-run"),
                "the decision is re-derivable from the record, and status derives it")
        #expect(!rendered.contains("teardown-held-by"),
                "nothing held this teardown — the gap is a crash, not a gate")
    }

    // MARK: Status — a teardown that has BEGUN

    @Test func `a teardown this run began and has not finished reads as running`() throws {
        // The started stage, written before the hook: `decided-not-run` says
        // it will NOT be run, and saying that about a teardown whose hook is
        // alive is a definite false statement for the hook's whole life.
        let mine = Epoch.minted()
        let rendered = try statusLines(of: settledDeclared(
            fact: TeardownFact(started: true, hook: nil, reclaim: nil)),
            ownedBy: mine, readBy: mine)

        #expect(rendered.contains("teardown: running"),
                "the record says the run began, and nothing has come of it yet")
        #expect(!rendered.contains("teardown: decided-not-run"),
                "which is the opposite of the statement this shape used to carry")
        #expect(!rendered.contains("teardown-reclaim"),
                "and no outcome is predicted for a stage that has not reported one")
    }

    @Test func `a teardown begun by a run that is gone is never reported as running`() throws {
        // The crash window, made classifiable rather than guessed at: the
        // started stage is on the record and no outcome ever followed it.
        // There is NO resume — a follow-up may legitimately occupy the
        // directory after a restart, and a caller argv is not idempotent — so
        // a later reader is told exactly that.
        let rendered = try statusLines(of: settledDeclared(
            fact: TeardownFact(started: true, hook: nil, reclaim: nil)),
            ownedBy: Epoch.minted(), readBy: Epoch.minted())

        #expect(rendered.contains("teardown: started-not-resumed"),
                "another run began this teardown and this one will not take it up")
        #expect(!rendered.contains("teardown: running"),
                "nothing here is running, and a reader must not be told it is")
        #expect(!rendered.contains("teardown: decided-not-run"),
                "and it is not the never-began shape either — that is the point of the stage")
    }

    @Test func `a row about a teardown in flight never says the directory is held`() throws {
        let mine = Epoch.minted()
        let started = TeardownFact(started: true, hook: nil, reclaim: nil)

        let live = try listedRow(of: settledDeclared(fact: started),
                                 ownedBy: mine, readBy: mine)
        #expect(live.rendered.contains("teardown: running"), """
            `held` on a row means a directory kept on purpose; a directory being \
            deleted right now is the opposite claim
            """)

        let abandoned = try listedRow(of: settledDeclared(fact: started),
                                      ownedBy: Epoch.minted(), readBy: mine)
        #expect(abandoned.rendered.contains("teardown: started-not-resumed"))
    }

    @Test func `a run that happened is never also reported held`() throws {
        // The two are exclusive by construction — held is derived from the
        // ABSENCE of a fact — and the rendering must keep them so.
        let rendered = try statusLines(of: settledDeclared(
            fact: TeardownFact(hook: TeardownFact.Hook(exit: 0, deadlineExpired: false,
                                                       diagnostics: ""),
                               reclaim: .removed)))

        #expect(!rendered.contains("teardown-held-by"),
                "a fact and a hold are contradictory claims, and only the fact is true")
    }

    // MARK: Both surfaces — conditional, so nothing existing moves

    @Test func `an undeclared dispatch carries no teardown lines anywhere`() throws {
        // GUARD — green from the skeleton onward, and the decision that keeps
        // every existing rendering pin unmoved: teardown lines exist only for
        // a dispatch that declared one. An undeclared dispatch keeping its
        // directory is a choice, not a state to report.
        let record = settledDeclared(declared: false)
        let status = try statusLines(of: record)
        #expect(!status.contains("teardown"),
                "no fact, no hold, no line — declaring nothing means nothing to say")

        let row = try listedRow(of: settledDeclared(declared: false))
        #expect(!row.rendered.contains("teardown"),
                "and the listing grammar for an ordinary record is exactly the v5 grammar")
    }

    // MARK: Listing — the bounded word

    @Test func `a list row carries the bounded teardown word`() throws {
        let reclaimed = try listedRow(of: settledDeclared(
            fact: TeardownFact(hook: TeardownFact.Hook(exit: 0, deadlineExpired: false,
                                                       diagnostics: ""),
                               reclaim: .removed)))
        #expect(reclaimed.rendered.contains("teardown: reclaimed"), """
            one renderer-owned word per row — a caller scanning a fleet reads which \
            directories are gone without opening a record
            """)

        let held = try listedRow(of: settledDeclared(containment: .fault))
        #expect(held.rendered.contains("teardown: held"),
                "and which are being kept on purpose; the WHY belongs to status")
    }
}
