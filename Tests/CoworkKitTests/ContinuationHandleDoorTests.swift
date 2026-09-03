@testable import CoworkKit
import Foundation
import Testing

/// `ContinuationHandle.read` is the ONE door every reader of a handle goes
/// through, and it is record-first.
///
/// The order is the whole of it. The stored field was taken off the bytes as
/// they streamed past, before any bound applied; the transcript is a
/// two-thousand byte tail of whatever survived one. Where both answer, the one
/// that saw the whole stream wins — and where only the transcript answers, it
/// still does, because every record on every disk sealed before this field
/// existed has nothing else to offer.
@Suite
struct ContinuationHandleDoorTests {

    private func output(_ text: String) -> RetainedOutput {
        RetainedOutput(standardOutput: Transcript(text: text))
    }

    @Test func `prefers the handle the record captured`() {
        let handle = ContinuationHandle.read(
            "session_id", stored: "S-CAPTURED",
            from: output("{\"session_id\":\"S-IN-THE-TAIL\"}"))

        #expect(handle == "S-CAPTURED", """
        the stored handle saw the whole stream; the transcript saw the last two thousand \
        bytes of it. Where they disagree the complete observation is the answer
        """)
    }

    @Test func `falls back to the transcript for a record sealed without one`() {
        let handle = ContinuationHandle.read(
            "session_id", stored: nil,
            from: output("{\"session_id\":\"S-IN-THE-TAIL\"}"))

        #expect(handle == "S-IN-THE-TAIL")
    }

    @Test func `answers nothing when neither has anything to say`() {
        #expect(ContinuationHandle.read("session_id", stored: nil,
                                        from: output("no handle here")) == nil)
        #expect(ContinuationHandle.read("session_id", stored: nil, from: nil) == nil)
    }

    @Test func `keeps the last object in a transcript, as it always has`() {
        let handle = ContinuationHandle.read(
            "session_id", stored: nil,
            from: output("{\"session_id\":\"S-early\"}\n{\"session_id\":\"S-late\"}"))

        #expect(handle == "S-late",
                "a backend printing a stream ends with the object describing the finished run")
    }

    @Test func `treats an empty stored handle as nothing stored`() {
        // A store that wrote an empty string wrote no handle. Reading it as one
        // would send a resume out with nothing in it and call the result a
        // failed continuation rather than a missing one.
        let handle = ContinuationHandle.read(
            "session_id", stored: "",
            from: output("{\"session_id\":\"S-IN-THE-TAIL\"}"))

        #expect(handle == "S-IN-THE-TAIL")
    }
}
