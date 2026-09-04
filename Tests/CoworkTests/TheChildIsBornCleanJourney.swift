//: @use-case:dispatch.start.the_child_inherits_exactly_the_handles_it_was_given
import Foundation
import Testing

/// The journey for `dispatch.start.the_child_inherits_exactly_the_handles_it_was_given`.
///
/// The word the row turns on is EXACTLY. Not "no secrets leaked" and not "the
/// pipes work" — the set the child holds is the set cowork built for it, and
/// anything else in it arrived by accident. So the assertions here are about
/// whole sets rather than about absent members: every environment key the
/// worker has, and every descriptor number it can reach.
///
/// The row's precondition asks for cowork to be started with leaked descriptors
/// and a dirtied signal mask. That is not reachable from here and the journey
/// says so rather than pretending: `Foundation.Process`, which is how a test
/// starts anything, sanitises both on the way out — it spawns with close-on-exec
/// by default and an empty mask. Measured, not assumed. What remains provable is
/// the claim that matters to a caller: whatever cowork was holding, the child
/// holds only its own three handles, only the environment built for it, and no
/// signal it cannot be stopped by.
@Suite
struct TheChildIsBornCleanJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private func statusAfterRunning(_ backends: String, on backend: String) throws -> String {
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "report what you were born with", "backend": backend,
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 30]) },
        ], environment: try stage.configured(backends))
        return try #require(replies[3]).text
    }

    @Test func `the child holds its own three handles and no other number at all`() throws {
        let said = spokenOnStdout(try statusAfterRunning(
            stage.backend("handles", running: try stage.script("handles", """
            n=3
            while [ $n -le 40 ]; do
              if [ -e /dev/fd/$n ]; then echo "EXTRA $n"; fi
              n=$((n+1))
            done
            if [ -p /dev/fd/1 ]; then echo 'STDOUT-IS-COWORKS-PIPE'; fi
            if [ -p /dev/fd/2 ]; then echo 'STDERR-IS-COWORKS-PIPE'; fi
            cat > /dev/null
            echo 'STDIN-REACHED-ITS-END'
            exit 0
            """)), on: "handles"))

        #expect(said.contains("STDOUT-IS-COWORKS-PIPE"))
        #expect(said.contains("STDERR-IS-COWORKS-PIPE"))
        // A backend that carries its task in argv is handed nothing on stdin,
        // and the handle is closed rather than left open — a worker that reads
        // its own stdin must reach an end rather than wait for a write that is
        // not coming.
        #expect(said.contains("STDIN-REACHED-ITS-END"))
        #expect(!said.contains("EXTRA "),
                "everything else cowork holds stayed cowork's")
    }

    @Test func `the child's environment is exactly the one built for this dispatch`() throws {
        // DRIVER — the real binary's CLI spawn. ADR 015 adds one named,
        // reviewed variable; the whole-set assertion remains exact.
        // `env` itself, with no shell between it and the spawn. A shell adds
        // `PWD`, `SHLVL` and `_` of its own the moment it starts, and a journey
        // that read those would be measuring bash rather than cowork — which is
        // fatal to a test whose whole claim is that the set is exact. The task
        // goes down stdin because there is no argument for it to replace.
        let said = spokenOnStdout(try statusAfterRunning("""
        [cli.environment]
        executable = "/usr/bin/env"
        args = []
        task_delivery = "stdin_raw"

        [cli.environment.env]
        BACKEND_MODEL = "the-one-this-row-declared"

        """, on: "environment"))

        let keys = Set(said.split(separator: "\n").compactMap {
            $0.split(separator: "=", maxSplits: 1).first.map(String.init)
        })
        // Named one by one rather than checked for absences, because "nothing
        // leaked" is satisfied by a build that quietly ADDS something nobody
        // reviewed. The account values, cowork's reviewed path, the mark that
        // says whose worker this is, the two doors in, and the row's own entry.
        //
        // `COWORK_MESSAGE_PATH` joined the set on 2026-09-04, deliberately and
        // under review: it is where a worker speaks WITHOUT stopping, and it is
        // sealed with the declaration's own token rather than a second secret.
        // This is the reviewed addition the comment above asks for, not the
        // quiet one it exists to catch.
        // `COWORK_ASK_PATH` and `COWORK_ANSWER_PATH` joined it the same day and
        // under the same review: they are the two halves of `ask_parent`, where
        // a worker puts a question it is STOPPED on and where it watches for the
        // answer. Both are file paths inside the same per-dispatch directory
        // under the same secret, so what a worker can reach is unchanged and
        // only what it can SAY has widened.
        #expect(keys == ["PATH", "HOME", "USER", "LANG",
                         "COWORK_DISPATCH_ID", "COWORK_ROOT_ID",
                         "COWORK_DECLARE_PATH", "COWORK_DECLARE_TOKEN",
                         "COWORK_MESSAGE_PATH",
                         "COWORK_ASK_PATH", "COWORK_ANSWER_PATH",
                         "BACKEND_MODEL"])
    }

    @Test func `the child can be stopped by a signal it was not born blocking`() throws {
        // `USR1` rather than the signals containment itself uses, so this reads
        // the child's mask as a whole rather than the two numbers cowork
        // happens to send. A worker born with a signal blocked survives it, and
        // the survival is the only way to see the mask from outside.
        let status = try statusAfterRunning(
            stage.backend("masked", running: try stage.script("masked", """
            kill -USR1 $$
            echo 'SURVIVED-A-SIGNAL-THAT-SHOULD-HAVE-ENDED-ME'
            """)), on: "masked")

        #expect(status.contains("diagnostic: signal=30"), "SIGUSR1 ended it, as its default does")
        #expect(!spokenOnStdout(status).contains("SURVIVED"))
    }
}
//: @use-case:end dispatch.start.the_child_inherits_exactly_the_handles_it_was_given
