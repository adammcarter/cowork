//: @use-case:dispatch.output.what_the_worker_said_survives_its_ending
import Foundation
import Testing

/// The journey for `dispatch.output.what_the_worker_said_survives_its_ending`.
///
/// The row claims two things about a worker that has finished: what it printed
/// is kept, and the channel it printed on is kept with it. Neither can be shown
/// by handing a string to a function — a channel only exists once there are two
/// real pipes on a real process, and "they stayed apart" is a claim about what
/// arrived on which of them.
///
/// The second half is the half that bites. A failure that says nothing is
/// useless, and a worker almost always says why it failed on stderr — so a
/// build that captured output only from workers it judged successful, or that
/// flattened both channels into one invented transcript, would lose exactly the
/// evidence a caller came for.
@Suite
struct WhatAWorkerSaidSurvivesItsEndingJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    // The private `spokenOnStderr` that used to sit here is gone. Its comment
    // said `JourneyStage` had no reader "because stderr is the last section of
    // the rendering" — which stopped being true when `--- standing ---` moved
    // below the two channel blocks. The shared reader in `JourneyStage.swift`
    // stops at the next block cowork opened; this copy ran to the end of the
    // string and would have taken a caller's standing prose for the worker's
    // stderr.

    private func statusAfterRunning(_ worker: String, named name: String) throws -> String {
        let environment = try stage.configured(
            stage.backend(name, running: try stage.script(name, worker)))
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "say something on each channel", "backend": name,
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 30]) },
        ], environment: environment)
        return try #require(replies[3]).text
    }

    @Test func `each channel arrives labelled, and neither is folded into the other`() throws {
        let status = try statusAfterRunning("""
        echo 'THE-ANSWER-ON-STDOUT'
        echo 'THE-WARNING-ON-STDERR' >&2
        """, named: "twochannels")

        let said = spokenOnStdout(status)
        let warned = spokenOnStderr(status)
        #expect(said.contains("THE-ANSWER-ON-STDOUT"), "what the worker printed is not lost")
        #expect(warned.contains("THE-WARNING-ON-STDERR"))
        #expect(!said.contains("THE-WARNING-ON-STDERR"),
                "which channel said a thing is part of what it means")
        #expect(!warned.contains("THE-ANSWER-ON-STDOUT"))
    }

    @Test func `a failing worker's diagnosis survives its failure`() throws {
        // The case the row exists for. A caller reading back a job that went
        // wrong wants the reason, and the reason is on stderr of a worker that
        // exited non-zero — so output captured only for workers judged
        // successful is output missing precisely where it was needed.
        let status = try statusAfterRunning("""
        echo 'WHAT-I-MANAGED-BEFORE-GIVING-UP'
        echo 'THE-REASON-I-GAVE-UP' >&2
        exit 3
        """, named: "failing")

        #expect(status.contains("verdict: failed"))
        #expect(status.contains("diagnostic: exit=3"), "the measurement, not a diagnosis of it")
        #expect(spokenOnStderr(status).contains("THE-REASON-I-GAVE-UP"),
                "a failure that says nothing is useless")
        #expect(spokenOnStdout(status).contains("WHAT-I-MANAGED-BEFORE-GIVING-UP"),
                "and the partial work it did survives alongside the reason")
    }
}
//: @use-case:end dispatch.output.what_the_worker_said_survives_its_ending
