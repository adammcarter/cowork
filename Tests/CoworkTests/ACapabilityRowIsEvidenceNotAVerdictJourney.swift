//: @use-case:capabilities.a_row_states_evidence_and_never_a_verdict
import Foundation
import Testing

/// The journey for `capabilities.a_row_states_evidence_and_never_a_verdict`.
///
/// The first design said `runnable`, and it overstates. A `stat` establishes
/// that a pathname names an executable file at one instant; it does not
/// establish that the image starts, that it speaks the declared protocol, that
/// a credential it needs is present, or that the bytes behind the name are
/// still the bytes that were looked at. Two evidence layers replaced the word,
/// and the words that would let a caller skip reading them were DELETED:
///
/// ```
///   gone: runnable · available · usable · recommended · context_dependent
///   gone: any aggregate row status, colour, heading, ordering or summary
///         that recombines "accepted" and "candidate" into "ready"
/// ```
///
/// `context_dependent` went for a different reason and it is worth keeping
/// straight: this build cannot reach it — `ChildEnvironment.reviewedPath` is a
/// fixed constant with no relative or empty component and PATH is protected —
/// and shipping an unreachable case is shipping an untested public promise.
///
/// And interactive support stays `configured_unverified` (ADR 007 clause 8)
/// however good the filesystem evidence looks. A look can never promote a
/// declared capability to a proven one.
@Suite
struct ACapabilityRowIsEvidenceNotAVerdictJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private func executable(_ name: String) throws -> String {
        let file = URL(fileURLWithPath: stage.path(name))
        try "#!/bin/sh\nprintf 'CAPABILITY JOURNEY: never started by a look\\n'\n"
            .write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: file.path)
        return file.path
    }

    /// One backend of every shape, so the forbidden vocabulary has every
    /// opportunity to appear.
    private func configured() throws -> [String: String] {
        try stage.configured("""
        [cli.present]
        executable = "\(try executable("present-agent"))"
        args = ["{task}"]
        task_delivery = "argv"
        session = true

        [cli.absent]
        executable = "\(stage.path("nowhere/agent"))"
        args = ["{task}"]
        task_delivery = "argv"

        [cli.unbuildable]
        executable = "/bin/sh"
        args = ["-c", "true"]
        task_delivery = "stdin_json_stream_user"

        [provider.omlx]
        base_url = "http://127.0.0.1:1"
        kind = "anthropic"
        """)
    }

    @Test(arguments: vocabularyThatMustNotExist)
    func `never uses a word that would let a caller skip the evidence`(word: String) throws {
        let answer = try capabilityAnswer(from: try configured())

        #expect(answer.rows.count == 4, "no rows came back, so this proved nothing: \(answer.raw)")
        #expect(!usesTheWord(word, in: answer.raw),
                "`\(word)` is on the wire, where the design deleted it: \(answer.raw)")
    }

    @Test func `carries no aggregate verdict of its own`() throws {
        // The state matrix is explicit precisely so nothing has to be inferred
        // from it — and so nothing may be summarised out of it either.
        let answer = try capabilityAnswer(from: try configured())

        #expect(answer.rows.count == 4, "no rows came back, so this proved nothing: \(answer.raw)")
        for row in answer.rows {
            #expect(row["status"] == nil,
                    "\(row.backend) carries a status line, which is a verdict by another name")
            #expect(row["verdict"] == nil, "\(row.backend) carries a verdict")
            #expect(row["ok"] == nil, "\(row.backend) carries an aggregate")
        }
    }

    @Test func `claims no capability the snapshot never recorded`() throws {
        // This test USED to assert `interactive: configured_unverified` and
        // `session: configured_unverified`. The naming audit killed both: they
        // were hardcoded constants, and `Descriptor` records no session field
        // at all, so a row for a backend whose configuration never mentioned
        // sessions was claiming a declaration nobody wrote. ADR 007 clause 8
        // makes DESCRIPTOR-DECLARED support unverified; it does not license
        // inventing the declaration — and hardcoding `not_declared` would be
        // the same lie facing the other way.
        //
        // The fields were absent while the snapshot could not tell the two
        // apart. The live-session design is what makes it able to: a row either
        // SELECTS a reviewed session driver or it does not, so `not_declared`
        // is now a fact about the snapshot rather than a lie facing the other
        // way — and the fields return under ADR 031's names, `interactive` and
        // `resume`, over `not_declared | declared_unverified`.
        //
        // This fixture's `session = true` declares no driver, so it declares no
        // session. A bare boolean was never a protocol.
        let answer = try capabilityAnswer(from: try configured())

        let row = try #require(answer.row("present"), "\(answer.raw)")
        #expect(row["launch-preflight"] == "candidate",
                "the fixture proves nothing unless the filesystem evidence is good")
        #expect(row["interactive"] == "not_declared", """
            this row's `session = true` selects no driver, and a bare boolean was \
            never a protocol: \(answer.raw)
            """)
        #expect(row["resume"] == "not_declared", """
            and resume is a SEPARATE fact: a worker can hold a conversation and be \
            unable to resume a finished one, or the reverse: \(answer.raw)
            """)
        #expect(row["session"] == nil, """
            the old aggregate word does not come back beside them: \(answer.raw)
            """)
        #expect(!answer.raw.contains("configured_unverified"), """
            and neither does the old spelling of the provenance: \(answer.raw)
            """)
    }

    /// The fixture above, plus one row that actually SELECTS a reviewed driver.
    ///
    /// Deliberately separate. A `[cli.x.session]` sub-table is a shape today's
    /// reader refuses outright, so putting it in `configured()` would make the
    /// whole file unservable and take nine shipped guarantees dark with it —
    /// they would stop failing for their own reasons and start failing for this
    /// one. One new test carries the cost instead.
    private func configuredWithOneDeclaringRow() throws -> [String: String] {
        try stage.configured("""
        [cli.present]
        executable = "\(try executable("present-agent"))"
        args = ["{task}"]
        task_delivery = "argv"

        # No `session = true` beside the table: a scalar and a table cannot
        # share one key, and the table is the declaration. The bare boolean is
        # what the OTHER fixture uses, precisely because it declares nothing.
        [cli.present.session]
        driver = "cowork-session-v1"

        [cli.absent]
        executable = "\(stage.path("nowhere/agent"))"
        args = ["{task}"]
        task_delivery = "argv"

        [cli.unbuildable]
        executable = "/bin/sh"
        args = ["-c", "true"]
        task_delivery = "stdin_json_stream_user"

        [provider.omlx]
        base_url = "http://127.0.0.1:1"
        kind = "anthropic"
        """)
    }

    @Test func `the interactive field is derived from the row rather than constant`() throws {
        // The risk this test's own comment named and then did not test against.
        // Hardcoding `not_declared` is "the same lie facing the other way" as
        // hardcoding `configured_unverified` was — and a snapshot with one row
        // that selects a reviewed driver and three that do not is the only
        // fixture that can tell a derived field from a constant one.
        let answer = try capabilityAnswer(from: try configuredWithOneDeclaringRow())

        let declared = try #require(answer.row("present"), "\(answer.raw)")
        #expect(declared["interactive"] == "declared_unverified", "\(answer.raw)")

        for name in ["absent", "unbuildable", "omlx"] {
            let row = try #require(answer.row(name), "\(answer.raw)")
            #expect(row["interactive"] == "not_declared",
                    "\(name) selects no driver, so it declares no session: \(answer.raw)")
        }
    }

    @Test func `states its evidence basis rather than a promise about the future`() throws {
        let answer = try capabilityAnswer(from: try configured())

        #expect(answer.snapshotRevision != nil,
                """
                    a row's admission facts and frozen pathnames come from one snapshot, and \
                    the answer says which: \(answer.raw)
                    """)
        let row = try #require(answer.row("present"), "\(answer.raw)")
        #expect(row["launch-preflight-basis"] == "filesystem_check")

        // The wording the v4 correction insisted on: an absolute path is
        // evidence ABOUT THE PATHNAME. Replacement and symlink races remain, so
        // the claim stops at the name and never reaches the bytes.
        for overclaim in ["exact file", "same binary", "will run", "guaranteed",
                          "is running", "proven"] {
            #expect(!answer.raw.contains(overclaim),
                    "the answer promises `\(overclaim)`, which a look cannot buy")
        }
    }

    @Test func `does not reorder or rank the backends by how good they look`() throws {
        // Ordering is a summary too: a build that put candidates first would be
        // recommending one without ever writing the word.
        let answer = try capabilityAnswer(from: try configured())

        #expect(answer.rows.count == 4, "no rows came back, so this proved nothing: \(answer.raw)")
        #expect(answer.backends == answer.backends.sorted(),
                """
                    rows come back in one stable order nobody can read a preference into: \
                    \(answer.backends)
                    """)
    }
}
//: @use-case:end capabilities.a_row_states_evidence_and_never_a_verdict
