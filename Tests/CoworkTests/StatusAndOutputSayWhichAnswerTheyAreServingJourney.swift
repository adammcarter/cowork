//: @use-case:dispatch.output.status_and_output_say_which_answer_they_are_serving
import Foundation
import Testing

/// The journey for `dispatch.output.status_and_output_say_which_answer_they_are_serving`.
///
/// **TWO TOOLS ANSWERED THE SAME QUESTION DIFFERENTLY AND NEITHER SAID SO.**
/// Measured against the built binary at `ba886c6`, one settled
/// `stream_json_result` dispatch:
///
/// ```
///   status  →  48 bytes   the extracted answer, plus the continuation line
///   output  →  258 bytes  the raw stream-json transcript, progress lines and all
/// ```
///
/// `Registry.swift` replaces the retained transcript with the extractor's
/// `result` field for a `stream_json_result` row, and that is what `status`
/// renders. The sealed generation `output` pages from is the guardian's RAW
/// capture, sealed separately from the same run. Both are honest about
/// themselves — `output`'s own `bytes-retained: 258` matches what it serves —
/// and NO FIELD ON EITHER SURFACE names the difference. A caller comparing the
/// two sees disagreeing content and cannot tell design from defect.
///
/// **Why they are not made to agree.** Agreeing means one of them stops being
/// served, and both are wanted: the raw transcript is the only place the
/// worker's progress stream survives, and the extracted answer is the only
/// thing usable as an answer. Deleting either loses evidence. So each says what
/// it is serving, in ONE vocabulary — a second dialect would be two surfaces
/// able to disagree about the words for their own disagreement, which is the
/// defect wearing a hat.
///
/// **Both arms, and the raw arm is the one that makes this a measurement.** An
/// extracted row where the two disagree proves only that a constant can be
/// printed. A raw row where the two AGREE, in the same word, against a fixture
/// whose bytes really are identical, is what proves the word tracks reality.
/// The journey asserts the BYTES and the WORD together on both arms, so a build
/// that hard-coded either would fail the other.
@Suite
struct StatusAndOutputSayWhichAnswerTheyAreServingJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// The key both surfaces state, in the one spelling.
    static let servedKey = "served"
    /// What a surface says when the bytes it serves are the worker's transcript
    /// as captured.
    static let transcript = "transcript"

    /// The two shapes a dispatch's answer can take, as one claim each.
    enum Row: String, Sendable, CustomTestStringConvertible {
        /// The extractor replaces the transcript, so the two surfaces genuinely
        /// serve different bytes and must both say so.
        case extracted
        /// Nothing replaces anything, so the two surfaces serve the same bytes
        /// and must agree in the same word.
        case raw

        /// The answer the worker declares, and the only text the extracted form
        /// keeps.
        var answer: String { "SERVED-JOURNEY-ANSWER" }
        /// A line the worker prints that only the RAW transcript can carry — it
        /// is progress, and an extractor throws it away.
        var progress: String { "SERVED-JOURNEY-PROGRESS-NOT-THE-ANSWER" }

        var testDescription: String { rawValue }
    }

    private func station(_ row: Row) throws -> [String: String] {
        switch row {
        case .extracted:
            let worker = try stage.script("served-stream", #"""
            cat > /dev/null
            printf '%s\n' '{"type":"assistant","text":"SERVED-JOURNEY-PROGRESS-NOT-THE-ANSWER"}'
            printf '%s\n' '{"type":"result","subtype":"success","is_error":false,"result":"SERVED-JOURNEY-ANSWER","session_id":"served-session"}'
            exit 0
            """#)
            return try stage.configured("""
            [cli.served]
            executable = "/bin/sh"
            args = ["\(worker)", "--fixed"]
            task_delivery = "stdin_json_stream_user"
            output = "stream_json_result"
            verdict = "declared_result"
            continuation_field = "session_id"

            """)
        case .raw:
            // The SAME two lines on the wire, so the only difference between the
            // arms is what the configuration asks cowork to do with them. A raw
            // fixture that printed something else would be comparing two
            // dispatches rather than two readings of one shape.
            let worker = try stage.script("served-raw", #"""
            printf '%s\n' '{"type":"assistant","text":"SERVED-JOURNEY-PROGRESS-NOT-THE-ANSWER"}'
            printf '%s\n' '{"type":"result","subtype":"success","is_error":false,"result":"SERVED-JOURNEY-ANSWER","session_id":"served-session"}'
            exit 0
            """#)
            return try stage.configured(stage.backend("served", running: worker))
        }
    }

    @Test(arguments: [Row.extracted, Row.raw])
    func `each surface says which answer it is serving`(_ row: Row) throws {
        #expect(canaryIsAbsent)
        let environment = try station(row)

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": "SERVED JOURNEY: answer once",
                                             "backend": "served", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait", ["id": identifier(replies[2]),
                                               "timeout_seconds": 30]) },
            { replies in .call(id: 4, "dispatch_status", ["id": identifier(replies[2])]) },
            { replies in .call(id: 5, "dispatch_output", ["id": identifier(replies[2]),
                                                 "source": "stdout", "view": "text"]) },
        ], environment: environment)

        let settled = try #require(replies[4]).text
        let page = try #require(replies[5]).text

        // THE STAGING, before the measurement.
        #expect(fact("state", in: settled) == "succeeded",
                "the fixture must have run and ended cleanly: \(settled)")
        #expect(!(replies[5]?.isError ?? true), "the page was refused: \(page)")

        // WHAT EACH SURFACE ACTUALLY SERVED, in bytes, read before either is
        // asked to describe itself. This is what makes the words below a
        // measurement rather than a pair of constants: the fixture's own
        // behaviour decides whether they should match, and the assertions check
        // the words against THAT rather than against the arm's name.
        let onStatus = spokenOnStdout(settled)
        let onPage = servedText(of: page)
        let bytesAgree = onStatus == onPage

        switch row {
        case .extracted:
            #expect(!bytesAgree, """
            the two surfaces served the SAME bytes for a `stream_json_result` row, so this arm \
            is not exercising the disagreement it was written for — either the extractor stopped \
            replacing the transcript or the page stopped serving the raw capture. \
            status `\(onStatus)` / page `\(onPage)`
            """)
            #expect(onStatus.contains(row.answer) && !onStatus.contains(row.progress), """
            the status is not serving the extracted answer: \(onStatus)
            """)
            #expect(onPage.contains(row.progress), """
            the page is not serving the raw transcript — the progress line an extractor throws \
            away is missing from it: \(onPage)
            """)
        case .raw:
            #expect(bytesAgree, """
            the two surfaces served DIFFERENT bytes for a row that asks for no extraction at \
            all, which is a bigger finding than the one this journey was written for: \
            status `\(onStatus)` / page `\(onPage)`
            """)
        }

        // THE MEASUREMENT. Both surfaces state the key, in one vocabulary, and
        // the words agree exactly when the bytes do.
        let statusSays = field(Self.servedKey, in: settled)
        let pageSays = field(Self.servedKey, in: page)

        #expect(statusSays != nil, """
        `status` does not say which answer it is serving. For a `stream_json_result` row it \
        renders the EXTRACTED answer where the transcript would be — 48 bytes against the \
        page's 258, measured — and a caller comparing the two surfaces has nothing to tell \
        design from defect: \(settled)
        """)
        #expect(pageSays != nil, """
        `output` does not say which answer it is serving. It pages the raw sealed capture, \
        which is the right thing to serve and the wrong thing to serve silently when `status` \
        is showing something else: \(page)
        """)
        #expect(pageSays == Self.transcript, """
        the page describes itself as `\(pageSays ?? "nothing")`. It always serves the sealed \
        capture as the worker wrote it, so `\(Self.transcript)` is the only honest word for it: \
        \(page)
        """)

        #expect((statusSays == pageSays) == bytesAgree, """
        the two surfaces say `\(statusSays ?? "nothing")` and `\(pageSays ?? "nothing")`, and \
        the bytes they served \(bytesAgree ? "AGREE" : "DIFFER") — so the words are not tracking \
        what is actually being served. Two tools answering one question must agree, or say that \
        they do not: status `\(onStatus)` / page `\(onPage)`
        """)

        #expect(canaryIsAbsent)
    }
}

//: @use-case:end dispatch.output.status_and_output_say_which_answer_they_are_serving
