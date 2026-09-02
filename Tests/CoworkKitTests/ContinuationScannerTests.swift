@testable import CoworkKit
import Foundation
import Testing

/// The handle is read off stdout AS THE BYTES GO PAST, before any bound applies.
///
/// **The measurement this suite exists for.** A handle used to be read only
/// AFTER the run, out of the retained transcript — a two-thousand byte TAIL,
/// behind a one-mebibyte ring. A backend that prints its handle ONCE, on the
/// first line, therefore lost it on every real run: measured 2026-09-02, none
/// of 187 codex-family dispatch records on disk had ever captured one, and a
/// run that streamed 4.8 MB retained 1,992 bytes of the wrong end.
///
/// So the scanner sits in front of the ring, not behind it, and the rules it
/// keeps are the ones the reading door already documents — LAST match wins,
/// because a backend printing a stream ends with the object describing the
/// finished run.
@Suite
struct ContinuationScannerTests {

    /// One stream, fed as a single chunk, and the handle it must leave behind.
    struct StreamCase: Sendable, CustomTestStringConvertible {
        let name: String
        let field: String
        let text: String
        let handle: String?

        var testDescription: String { name }
    }

    private static let streams = [
        StreamCase(name: "the first line, and nothing after it says anything",
                   field: "thread_id",
                   text: "{\"type\":\"thread.started\",\"thread_id\":\"T-1\"}\n"
                       + "{\"type\":\"item.completed\"}\n",
                   handle: "T-1"),
        StreamCase(name: "CRLF frames",
                   field: "thread_id",
                   text: "{\"thread_id\":\"T-CRLF\"}\r\n{\"type\":\"done\"}\r\n",
                   handle: "T-CRLF"),
        StreamCase(name: "the field is never named",
                   field: "thread_id",
                   text: "{\"type\":\"thread.started\",\"session_id\":\"S-1\"}\n",
                   handle: nil),
        StreamCase(name: "a number where a handle should be is not a handle",
                   field: "thread_id",
                   text: "{\"thread_id\":17}\n",
                   handle: nil),
        StreamCase(name: "null is not a handle either",
                   field: "thread_id",
                   text: "{\"thread_id\":null}\n",
                   handle: nil),
        StreamCase(name: "an object at the key is not a handle",
                   field: "thread_id",
                   text: "{\"thread_id\":{\"id\":\"T-NESTED\"}}\n",
                   handle: nil),
        StreamCase(name: "the empty string says nothing, exactly as the reading door has it",
                   field: "thread_id",
                   text: "{\"thread_id\":\"\"}\n",
                   handle: nil),
        StreamCase(name: "two matches: the LAST one wins",
                   field: "session_id",
                   text: "{\"session_id\":\"S-first\"}\n{\"session_id\":\"S-last\"}\n",
                   handle: "S-last"),
        StreamCase(name: "a later line that names the field badly leaves the good one standing",
                   field: "session_id",
                   text: "{\"session_id\":\"S-good\"}\n{\"session_id\":42}\n",
                   handle: "S-good"),
        StreamCase(name: "a JSON array is not an object",
                   field: "thread_id",
                   text: "[{\"thread_id\":\"T-IN-A-LIST\"}]\n",
                   handle: nil),
        StreamCase(name: "a line that is not JSON at all is skipped rather than fatal",
                   field: "thread_id",
                   text: "starting up...\n{\"thread_id\":\"T-2\"}\nnot json either\n",
                   handle: "T-2"),
        StreamCase(name: "the final line arrives without its newline",
                   field: "thread_id",
                   text: "{\"type\":\"start\"}\n{\"thread_id\":\"T-UNTERMINATED\"}",
                   handle: "T-UNTERMINATED"),
        StreamCase(name: "blank lines between frames",
                   field: "thread_id",
                   text: "\n\n{\"thread_id\":\"T-3\"}\n\n",
                   handle: "T-3"),
    ]

    private func scanned(_ sample: StreamCase) -> String? {
        let scanner = ContinuationScanner(field: sample.field)
        scanner.consume(Data(sample.text.utf8))
        return scanner.finish()
    }

    @Test(arguments: streams)
    func `reads the configured field out of one stream`(_ sample: StreamCase) {
        #expect(scanned(sample) == sample.handle)
    }

    @Test func `keeps a handle printed before more than a ring of noise`() {
        // The defect, reproduced at the scanner: the handle is on line one and
        // the ring's whole capacity of chatter follows it. A reader that waited
        // for the transcript would be holding the last two thousand bytes of
        // the noise and none of this.
        let scanner = ContinuationScanner(field: "thread_id")
        scanner.consume(Data("{\"type\":\"thread.started\",\"thread_id\":\"T-EARLY\"}\n".utf8))
        let noise = Data("{\"type\":\"item.completed\",\"text\":\"working\"}\n".utf8)
        var written = 0
        while written < RetentionBudget.default.liveBytesPerSource {
            scanner.consume(noise)
            written += noise.count
        }

        #expect(scanner.finish() == "T-EARLY",
                """
                the handle is captured where the bytes are, not where the tail is. \
                \(written) bytes of noise followed it — more than one ring holds
                """)
    }

    @Test func `assembles a line the pipe split across chunks`() {
        // A pipe delivers what it delivers. A JSON object arriving in three
        // reads is one line, and a scanner that judged each delivery on its own
        // would see three fragments and no object.
        let scanner = ContinuationScanner(field: "thread_id")
        for chunk in ["{\"type\":\"thread.st", "arted\",\"thread_i", "d\":\"T-SPLIT\"}\n"] {
            scanner.consume(Data(chunk.utf8))
        }

        #expect(scanner.finish() == "T-SPLIT")
    }

    @Test func `never reports a fragment as a handle before its line is whole`() {
        let scanner = ContinuationScanner(field: "thread_id")
        scanner.consume(Data("{\"thread_id\":\"T-PART".utf8))

        #expect(scanner.handle == nil,
                "an unterminated line is not evidence yet; only the stream ending settles it")
    }

    @Test func `abandons a line past the bound and still finds the next match`() {
        // A worker that never writes a newline must not be able to make cowork
        // buffer for ever — but abandoning one line may not cost the ones after
        // it. Both halves, in one test, because a build that dropped the rest of
        // the stream would pass an assertion about the bound alone.
        let scanner = ContinuationScanner(field: "thread_id")
        scanner.consume(Data("{\"thread_id\":\"T-BURIED\",\"pad\":\"".utf8))
        let filler = Data(repeating: UInt8(ascii: "x"), count: 8 * 1024)
        var written = 0
        while written <= ContinuationScanner.lineBound {
            scanner.consume(filler)
            written += filler.count
        }
        scanner.consume(Data("\"}\n{\"thread_id\":\"T-AFTER\"}\n".utf8))

        #expect(scanner.finish() == "T-AFTER",
                "the oversized line is abandoned at the next newline, and scanning resumes")
    }

    @Test func `abandons an oversized line rather than reporting what it contained`() {
        let scanner = ContinuationScanner(field: "thread_id")
        scanner.consume(Data("{\"thread_id\":\"T-BURIED\",\"pad\":\"".utf8))
        let filler = Data(repeating: UInt8(ascii: "x"), count: 8 * 1024)
        var written = 0
        while written <= ContinuationScanner.lineBound {
            scanner.consume(filler)
            written += filler.count
        }
        scanner.consume(Data("\"}\n".utf8))

        #expect(scanner.finish() == nil,
                """
                a line nobody buffered is a line nobody read. Reporting a handle out of a \
                prefix would be cowork answering from evidence it deliberately dropped
                """)
    }

    @Test func `a scanner nobody gave a field to reads nothing`() {
        // An empty `continuation_field` is a row declaring no mechanism, and it
        // is a value like any other: nothing is read, and nothing is claimed.
        let scanner = ContinuationScanner(field: "")
        scanner.consume(Data("{\"\":\"EMPTY-KEY\"}\n".utf8))

        #expect(scanner.finish() == nil)
    }

    @Test func `finishing twice answers the same both times`() {
        // The ring flushes at its freeze and the value is then read off the
        // snapshot. An answer that moved between those two would be a handle
        // whose presence depended on who asked first.
        let scanner = ContinuationScanner(field: "thread_id")
        scanner.consume(Data("{\"thread_id\":\"T-STABLE\"}".utf8))

        #expect(scanner.finish() == "T-STABLE")
        #expect(scanner.finish() == "T-STABLE")
    }
}
