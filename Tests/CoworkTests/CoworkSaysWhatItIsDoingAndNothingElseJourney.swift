//: @use-case:protocol.cowork_says_its_own_events_and_carries_nobody_elses_words
import Foundation
import Testing

/// COWORK, OVER THE WIRE, SAYING WHAT IT IS DOING.
///
/// Before this a caller learned about cowork's own troubles as a refusal or not
/// at all: a worker spawned, a bound that ran out and a record that could not be
/// settled were all invisible from the other side of the transport. The protocol
/// has a place for exactly this, and these arms drive the real binary through it.
///
/// **Every string this file plants is fake and inert.** The credential is a
/// sentinel no machine issues, the task is a sentence, and the worker is
/// `printf` and `sleep`. The canary is asserted before and after regardless.
///
/// The two properties, and the second is the one worth the file:
///
/// ```
///   the client's floor is respected      nothing below it is sent
///   nothing anybody else wrote is sent   not the credential cowork resolved,
///                                        not the caller's task, not a byte
///                                        the worker printed
/// ```
@Suite
struct CoworkSaysWhatItIsDoingAndNothingElseJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// A fake credential, above the redaction floor and sharing a prefix with
    /// nothing else here.
    private static let plantedCredential = "gq-log-PLANTED-CREDENTIAL-0f1"
    private static let plantedTask = "PLANTED-TASK-please-say-the-word"
    private static let plantedOutput = "PLANTED-OUTPUT-the-worker-spoke"

    // MARK: Cowork's own events reach a caller

    @Test func `a client hears the spawn and the ending, and nothing anybody else wrote`()
        throws
    {
        #expect(canaryIsAbsent)
        // The worker echoes the credential cowork put in its environment AND a
        // line of its own, so all three kinds of text cowork handles are in
        // flight at once while the diagnostics are being written.
        let environment = try stage.creditedStation("talker", worker: """
            printf '%s\\n' "$\(RedactedCredential.destination)"
            printf '%s\\n' '\(Self.plantedOutput)'
            """, secret: Self.plantedCredential)

        let outcome = try conversing([
            { _ in .initialize },
            { _ in .initialized },
            // ASKING IS WHAT STARTS IT. Cowork says nothing to a client that has
            // not asked to hear, so this one call is the whole opt-in.
            { _ in .request(id: 2, method: "logging/setLevel", params: ["level": "info"]) },
            { _ in .call(id: 3, "dispatch_start",
                         ["intent": "a diagnostics journey", "task": Self.plantedTask,
                          "backend": "talker", "workspace": NSNull()]) },
            { replies in .call(id: 4, "dispatch_wait",
                               ["id": minted(replies, at: 3), "timeout_seconds": 30]) },
        ], environment: environment, draining: 3)

        let said = logLines(outcome)
        let settled = try #require(outcome.replies[4]).text

        #expect(!said.isEmpty, """
        cowork said nothing at all. Every absence assertion below is then vacuously true, \
        so this is the arm that has to fail first.
        """)
        #expect(events(said).contains("worker.spawned"), """
        a worker holding a task is the first thing worth saying: \(events(said))
        """)
        #expect(events(said).contains("worker.reaped"), """
        and its ending is the second: \(events(said))
        """)
        #expect(events(said).contains("configuration.loaded"), """
        and what this server is serving from is the first thing a client hears when it asks \
        — three counts, which is what answers "why can I not see my backend": \(events(said))
        """)
        #expect(spokenOnStdout(settled).contains(Self.plantedOutput), """
        the worker really did print its line, so the plants were genuinely in cowork's \
        hands while it was writing diagnostics. \(settled)
        """)

        let wire = rendering(said)
        for planted in [Self.plantedCredential, Self.plantedTask, Self.plantedOutput] {
            #expect(!wire.contains(planted), """
            `\(planted)` reached a log notification. A log is a sink like any other and \
            carries cowork's own facts alone — a credential cowork resolved, a caller's \
            prose and a worker's bytes may none of them enter one: \(wire)
            """)
        }
        #expect(canaryIsAbsent)
    }

    // MARK: The client's floor

    @Test func `a client that asks for warnings only is sent no information`() throws {
        #expect(canaryIsAbsent)
        // A worker that outlives its row's ceiling, so there is a WARNING to
        // hear as well as the information that must not arrive.
        let script = try stage.script("loiterer", "sleep 30")
        let environment = try stage.configured(
            stage.backend("loiterer", running: script, ceilingSeconds: 1))

        let outcome = try conversing([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .request(id: 2, method: "logging/setLevel", params: ["level": "warning"]) },
            { _ in .call(id: 3, "dispatch_start",
                         ["intent": "a diagnostics journey", "task": Self.plantedTask,
                          "backend": "loiterer", "workspace": NSNull()]) },
            { replies in .call(id: 4, "dispatch_wait",
                               ["id": minted(replies, at: 3), "timeout_seconds": 30]) },
        ], environment: environment, draining: 3)

        let said = logLines(outcome)

        #expect(outcome.replies[2] != nil, """
        `logging/setLevel` was not answered at all. A server that declares the capability \
        and refuses the request has given the client no way to choose.
        """)
        #expect(events(said).contains("bound.expired"), """
        a bound running out is a WARNING and the client asked for warnings, so it is the \
        one thing that must arrive: \(events(said))
        """)
        #expect(said.contains { eventOf($0) == "bound.expired" && levelOf($0) == "warning" }, """
        and it is sent AT warning — a level is not decoration, it is what the gate compares \
        against: \(said)
        """)
        // EVERY line, with nothing excused. `configuration.loaded` is `info` and
        // is emitted by the very call this client made, so a gate that leaked
        // anything below `warning` would be caught here first.
        for line in said {
            #expect(!["debug", "info", "notice"].contains(levelOf(line) ?? ""), """
            \(eventOf(line) ?? "?") was sent at \(levelOf(line) ?? "?") to a client that \
            asked for warnings and above. A server that sends what a client asked not to \
            see is one whose logging gets turned off, after which it says nothing at all.
            """)
        }
        #expect(canaryIsAbsent)
    }

    /// THE ARM THAT PROTECTS EVERY CLIENT THAT NEVER HEARD OF THIS FEATURE.
    ///
    /// Measured, at `info` by default: `TheAccountingKeepsItsFactsApartJourney`
    /// failed with `Badly formed object around line 1, column 65538`. A reply
    /// past the pipe's 64 KiB buffer cannot be written in one call, and
    /// `StdioTransport.send` handles the short write by sleeping INSIDE the
    /// actor — so it is re-entrant, and a notification sent while a large reply
    /// is half-written splices itself through it.
    ///
    /// Cowork cannot fix the transport from here. What it can do is not be the
    /// thing that triggers it: a client that has not asked for logs is written
    /// to exactly as often as it was before this feature existed.
    @Test func `a client that never asks to hear anything is written to only in answer`()
        throws
    {
        #expect(canaryIsAbsent)
        let script = try stage.script("brief", "printf '%s\\n' 'done'")
        let environment = try stage.configured(stage.backend("brief", running: script))

        let outcome = try conversing([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a diagnostics journey", "task": Self.plantedTask,
                          "backend": "brief", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 30]) },
        ], environment: environment, draining: 3)

        let settled = try #require(outcome.replies[3]).text

        #expect(logLines(outcome).isEmpty, """
        cowork wrote to a client that never asked it to. Asking for logs is asking for a \
        second writer on the client's stream, and that is the client's decision to make \
        rather than cowork's to make for it: \(logLines(outcome))
        """)
        #expect(outcome.notifications.isEmpty, """
        and nothing else was sent either — the whole point is that this session's stdout is \
        byte-for-byte the shape it was before diagnostics existed: \(outcome.notifications)
        """)
        #expect(fact("state", in: settled) == "succeeded", """
        and the work went on exactly as it always did — a level is about what cowork SAYS \
        and never about what it does. \(settled)
        """)
        #expect(canaryIsAbsent)
    }
}

// MARK: Reading what cowork said

/// Every `notifications/message` cowork sent, in arrival order.
///
/// Filtered rather than taken whole: other notifications exist, and a journey
/// asserting "nothing below the floor was sent" would otherwise be defeated the
/// day cowork sends a progress heartbeat for an unrelated reason.
func logLines(_ outcome: Outcome) -> [[String: Any]] {
    outcome.notifications.filter { $0["method"] as? String == "notifications/message" }
}

func levelOf(_ line: [String: Any]) -> String? {
    (line["params"] as? [String: Any])?["level"] as? String
}

func eventOf(_ line: [String: Any]) -> String? {
    ((line["params"] as? [String: Any])?["data"] as? [String: Any])?["event"] as? String
}

func events(_ lines: [[String: Any]]) -> [String] {
    lines.compactMap(eventOf)
}

/// Every log notification as the bytes a client would actually receive.
///
/// The WHOLE object rather than the fields a reader happens to know about: an
/// absence assertion that only searched the keys it expected would pass for a
/// build that carried a secret in a field nobody thought to look at.
func rendering(_ lines: [[String: Any]]) -> String {
    lines.compactMap {
        (try? JSONSerialization.data(withJSONObject: $0)).map {
            String(decoding: $0, as: UTF8.self)
        }
    }.joined(separator: "\n")
}
//: @use-case:end protocol.cowork_says_its_own_events_and_carries_nobody_elses_words
