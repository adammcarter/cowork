//: @use-case:dispatch.output.retention_keeps_the_useful_end_and_admits_the_loss
import Foundation
import Testing

/// The journey for `dispatch.output.retention_keeps_the_useful_end_and_admits_the_loss`.
///
/// The row is a scar. The build being replaced kept the HEAD of a transcript,
/// so a worker that echoed its prompt filled the whole budget with the caller's
/// own words and the error that followed was dropped — a caller read two
/// thousand characters of their own question and none of the answer.
///
/// So the claim is threefold: the TAIL is what survives, the loss is stated
/// rather than silent, and a budget landing inside a multi-byte character drops
/// that character rather than handing back a mangled one. All three are about
/// bytes arriving down a real pipe from a real worker, which is why this runs
/// one instead of handing a string to a function.
@Suite
struct OutputRetentionJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private func transcript(of worker: String, named name: String) throws -> String {
        let environment = try stage.configured(
            stage.backend(name, running: try stage.script(name, worker)))
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "say far too much", "backend": name, "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 30]) },
        ], environment: environment)
        return try #require(replies[3]).text
    }

    @Test func `the end is kept, the beginning is dropped, and the loss is stated`() throws {
        let status = try transcript(of: """
        printf 'THE-OPENING-NOBODY-NEEDS'
        i=0
        while [ $i -lt 4000 ]; do printf 'A'; i=$((i+1)); done
        printf 'THE-CONCLUSION-WORTH-READING'
        """, named: "verbose")

        let kept = spokenOnStdout(status)
        #expect(kept.contains("THE-CONCLUSION-WORTH-READING"),
                "the end of a transcript is the useful end")
        #expect(!kept.contains("THE-OPENING-NOBODY-NEEDS"),
                "and a worker echoing its prompt must not fill the budget with it")
        #expect(status.contains("output-dropped-bytes: "), "loss is never silent")
        #expect(!status.contains("output-dropped-bytes: 0"))
    }

    @Test func `a budget landing inside a character drops that character rather than mangling it`()
        throws
    {
        // One ASCII byte, then two-byte characters. The budget boundary then
        // falls between the halves of one of them, which is the only case that
        // can produce a mangled character at all.
        let status = try transcript(of: """
        printf 'X'
        i=0
        while [ $i -lt 3000 ]; do printf 'é'; i=$((i+1)); done
        printf 'Z'
        """, named: "accented")

        let kept = spokenOnStdout(status)
        #expect(status.contains("output-dropped-bytes: "), "there was a boundary to land on")
        #expect(!status.contains("output-not-text"),
                "nothing had to be replaced to render this")
        #expect(!kept.contains("\u{FFFD}"), "and no half-character came back as a replacement")
        #expect(kept.hasSuffix("éZ"), "the tail is intact right up to the last byte")
    }
}
//: @use-case:end dispatch.output.retention_keeps_the_useful_end_and_admits_the_loss
