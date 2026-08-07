//: @use-case:dispatch.output.a_declaration_is_read_under_a_bound_or_not_at_all
import Foundation
import Testing

/// The journey for `dispatch.output.a_declaration_is_read_under_a_bound_or_not_at_all`.
///
/// The declaration channel is genuinely separate from stdout, which is what
/// keeps the verdict out of reach of retained bytes. That separation says
/// nothing about how the channel is READ, and it is read like this:
///
/// ```
///   fileExists(atPath:)      then
///   Data(contentsOf:)        unbounded, following whatever the path leads to,
///                            BEFORE the JSON is parsed or the token is checked
/// ```
///
/// The token stops a sibling speaking for this dispatch. It does not stop a
/// symlink to a gigabyte, a named pipe nobody will ever write to, or a swap
/// between the check and the use — and every worker on this machine runs as the
/// same user, so the file is not a trusted object merely because it is where
/// cowork said to put it.
@Suite
struct ADeclarationIsReadUnderABoundJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private func ending(of worker: String, named name: String,
                        ceilingSeconds: Int = 20) throws -> (status: String, seconds: TimeInterval)
    {
        let environment = try stage.configured(
            stage.backend(name, running: try stage.script(name, worker),
                          ceilingSeconds: ceilingSeconds))
        let started = Date()
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "OUTPUT JOURNEY: abuse the declaration path", "backend": name,
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": replies[2]?.text ?? "", "timeout_seconds": 40]) },
        ], environment: environment)
        return (try #require(replies[3]).text, Date().timeIntervalSince(started))
    }

    @Test func `a declaration path that is a symlink is refused and never followed`() throws {
        #expect(canaryIsAbsent)
        // A link to a file the worker could never have been given: what comes
        // back must not be a judgement about that file's contents, because
        // cowork must never have opened it.
        let elsewhere = stage.path("somebody-elses-file")
        try String(repeating: "OUTPUT JOURNEY: not mine\n", count: 2000)
            .write(toFile: elsewhere, atomically: true, encoding: .utf8)

        let ended = try ending(of: """
        rm -f "$COWORK_DECLARE_PATH"
        ln -s '\(elsewhere)' "$COWORK_DECLARE_PATH"
        exit 0
        """, named: "linker")

        #expect(ended.status.contains("state: succeeded"), "the exit code decided it")
        #expect(ended.status.contains("diagnostic: declare.not-a-regular-file"), """
        a link is refused BY NAME. `declare.malformed` would say cowork opened it and did \
        not like what was inside, which is a different and much worse claim: \(ended.status)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a declaration path that would block on open never holds the run`() throws {
        // A named pipe with no writer blocks the opener for ever. The worker has
        // gone, so nothing is ever going to open the other end — and an
        // unbounded read here wedges the supervisor, not merely this dispatch.
        let ended = try ending(of: """
        rm -f "$COWORK_DECLARE_PATH"
        mkfifo "$COWORK_DECLARE_PATH"
        exit 0
        """, named: "fifo")

        #expect(ended.seconds < 25, """
        the run took \(Int(ended.seconds)) seconds. a read that blocks on a pipe nobody will \
        write to is a cowork nobody can get an answer out of.
        """)
        #expect(ended.status.contains("state: succeeded"))
        #expect(ended.status.contains("diagnostic: declare.not-a-regular-file"),
                "\(ended.status)")
    }

    @Test func `a declaration past the maximum is refused before it is read`() throws {
        // Four megabytes of perfectly well-formed JSON. Reading it and then
        // rejecting it is the failure: the memory is spent by the time anything
        // has an opinion, and a worker can spend it again whenever it likes.
        let ended = try ending(of: #"""
        {
          printf '%s' '{"stop":"blocked","reason":"'
          yes 'OUTPUT JOURNEY: padding' | head -c 4000000 | tr -d '\n'
          printf '%s' '","token":"'"$COWORK_DECLARE_TOKEN"'"}'
        } > "$COWORK_DECLARE_PATH"
        exit 0
        """#, named: "enormous")

        #expect(ended.status.contains("state: succeeded"), "the exit code decided it")
        #expect(ended.status.contains("diagnostic: declare.too-large"), """
        the size is refused as a size. reporting it as malformed would say the statement was \
        broken when what was wrong was that it was never going to be read: \(ended.status)
        """)
    }

    @Test func `a field larger than any statement needs is refused`() throws {
        // Under the file maximum and still absurd. Validated `reason` text flows
        // verbatim into the verdict diagnostics a caller reads, so an uncapped
        // field is a worker's payload arriving by a route the output redactor
        // never sees.
        let ended = try ending(of: #"""
        {
          printf '%s' '{"stop":"blocked","reason":"'
          yes 'OUTPUT JOURNEY: padding' | head -c 200000 | tr -d '\n'
          printf '%s' '","token":"'"$COWORK_DECLARE_TOKEN"'"}'
        } > "$COWORK_DECLARE_PATH"
        exit 0
        """#, named: "verbose")

        #expect(ended.status.contains("state: succeeded"))
        #expect(ended.status.contains("diagnostic: declare.field-too-large"), "\(ended.status)")
        #expect(!ended.status.contains("state: blocked"),
                "a statement cowork could not accept did not decide the ending")
    }

    @Test func `a worker cannot make its own row unreadable through the declaration channel`()
        throws
    {
        // MEASURED on this build, 2026-08-06, not reasoned about. A worker that
        // seals a valid declaration with its own token and an eighteen-megabyte
        // `reason` gets all of it written verbatim into `record.json`, and the
        // file then exceeds the pre-decode limit a projection will read:
        //
        //     error: unreadable
        //     detail: the record is 18095744 bytes, over the 16777216-byte
        //             limit a projection will read; nothing cowork writes is
        //             that large
        //
        // The last clause of that message is the whole finding. Cowork DID write
        // it — from bytes a worker chose — and the dispatch has made itself
        // unlistable using nothing but the one door it was legitimately handed.
        let environment = try stage.configured(
            stage.backend("unlistable", running: try stage.script("unlistable", #"""
            {
              printf '%s' '{"stop":"blocked","reason":"'
              yes 'OUTPUTJOURNEYPADDING' | head -c 19000000 | tr -d '\n'
              printf '%s' '","token":"'"$COWORK_DECLARE_TOKEN"'"}'
            } > "$COWORK_DECLARE_PATH"
            exit 0
            """#)))

        let ran = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "OUTPUT JOURNEY: bury my own record", "backend": "unlistable",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": replies[2]?.text ?? "", "timeout_seconds": 60]) },
        ], environment: environment)
        let id = try #require(ran.replies[2]).text

        let page = try listedPage(from: environment)
        let row = try #require(page.row(id), "the dispatch is not in the listing at all: \(page.raw.prefix(400))")
        #expect(row["error"] == nil, """
        the worker made its own row unreadable: \(row["detail"] ?? "no detail"). a record's \
        size must be a function of what COWORK writes, never of what a worker sends.
        """)
        #expect(row["state"] != nil, "and a caller can still see what became of it")
    }

    @Test func `a small valid declaration is still accepted`() throws {
        // The other side of every bound above. A build that refused everything
        // would satisfy all four tests and break the feature, so the ordinary
        // case is asserted in the same suite.
        // A plain literal, not a raw one, so the backslash below is Swift's line
        // continuation and the shell receives one unbroken line. Inside a raw
        // literal it would arrive as a backslash within single quotes and
        // corrupt the JSON it is meant to be joining.
        let ended = try ending(of: """
        printf '%s' '{"stop":"blocked","reason":"OUTPUT JOURNEY: no credential",\
        "token":"'"$COWORK_DECLARE_TOKEN"'"}' > "$COWORK_DECLARE_PATH"
        exit 0
        """, named: "ordinary")

        #expect(ended.status.contains("state: blocked"), "\(ended.status)")
        #expect(ended.status.contains("verdict: blocked (declared)"))
    }
}
//: @use-case:end dispatch.output.a_declaration_is_read_under_a_bound_or_not_at_all
