//: @use-case:dispatch.verdict.an_exit_status_becomes_a_state
import Foundation
import Testing

/// The journey for `dispatch.verdict.an_exit_status_becomes_a_state`.
///
/// The row claims the weakest honest rule there is: zero succeeded, anything
/// else failed, and the number that decided it travels with the failure so a
/// caller reads the measurement rather than cowork's reading of it.
///
/// Proving it needs a real process because the rule is only worth anything if
/// the number reaching it is the one the kernel reported. A staged
/// `CompletedRun` proves the arithmetic and nothing about the wait status it
/// came from — and the decoding between them is where a killed worker once
/// read as a clean exit. Here a shell really does exit with each of these, and
/// what comes back is what a caller would be told.
@Suite
struct AnExitStatusBecomesAStateJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// What a caller reads back after a worker that exits with this status.
    ///
    /// The worker prints before it exits, so a status carrying no transcript is
    /// told apart from one whose worker never ran at all.
    private func ending(afterExiting status: Int32) throws -> String {
        let environment = try stage.configured(
            stage.backend("exiting", running: try stage.script("exiting", """
            printf 'the work happened'
            exit \(status)
            """)))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "end with \(status)", "backend": "exiting",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        return try #require(replies[3]).text
    }

    @Test func `a worker that exits zero is reported as succeeded`() throws {
        let status = try ending(afterExiting: 0)

        #expect(status.contains("state: succeeded"))
        #expect(status.contains("verdict: succeeded (exit_code_only)"))
        #expect(spokenOnStdout(status) == "the work happened",
                "and the worker really ran, so the verdict is about something")
        // Nothing is added to a success. A diagnostic here would be cowork
        // volunteering an interpretation of a number that needed none.
        #expect(!status.contains("diagnostic:"))
    }

    /// Six numbers rather than one, and each is a shape a shell can produce for
    /// its own reasons: an ordinary failure, a usage error, an arbitrary code a
    /// tool chose, a file that could not be executed, a command that was not
    /// found, and the top of the range. A rule tested on `1` alone would pass
    /// while any of the others were being read as something special.
    @Test(arguments: [1, 2, 42, 126, 127, 255] as [Int32])
    func `any non-zero exit is failed, carrying the status it saw`(code: Int32) throws {
        let status = try ending(afterExiting: code)

        #expect(status.contains("state: failed"))
        #expect(status.contains("verdict: failed (exit_code_only)"))
        #expect(status.contains("diagnostic: exit=\(code)"),
                "the measurement, in the caller's hands rather than summarised away")
        #expect(status.contains("diagnostic: cli.exit"),
                "and it says the number was an exit, not a signal")
        #expect(!status.contains("succeeded"),
                "no number other than zero may reach a success")
    }

    /// A worker that was KILLED rather than one that exited.
    ///
    /// Every arm above exits normally, so the half of this row's claim that
    /// says WHICH WORD the number gets — `and it says the number was an exit,
    /// not a signal` — was never exercised: the suite held no fixture that was
    /// killed at all. For a killed worker the number IS the signal, and calling
    /// it an exit code reports a measurement cowork never took (ADR 001
    /// clause 8): a reader who trusts the word goes looking for a program that
    /// returns 30 instead of for whatever killed it.
    ///
    /// `SIGUSR1` on purpose. Cowork's own containment reaches for `SIGTERM` and
    /// then `SIGKILL`, so a worker dying of either could be cowork's doing and
    /// the fixture would prove nothing about who ended it. Nothing in cowork
    /// sends `SIGUSR1`, so this death is unambiguously the worker's own.
    @Test func `a worker that was killed is reported by signal and never as an exit`() throws {
        let environment = try stage.configured(
            stage.backend("signalled", running: try stage.script("signalled", """
            printf 'the work happened'
            kill -USR1 $$
            sleep 5
            """)))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "stop by signal", "backend": "signalled",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        let status = try #require(replies[3]).text

        #expect(status.contains("state: failed"), """
        a worker the kernel killed is not a success and not still running: \(status)
        """)
        #expect(status.contains("diagnostic: cli.signal"), """
        the ending calls this an exit. The worker did not exit — it was killed by SIGUSR1, and \
        naming the number an exit code reports a measurement cowork never took: \(status)
        """)
        #expect(status.contains("diagnostic: signal=30"), """
        the number is not carried as a signal. SIGUSR1 is 30 on this platform, and the caller \
        needs the number under the word that says what kind of number it is: \(status)
        """)
        #expect(!status.contains("diagnostic: cli.exit"), """
        both words are present, so the ending says the number was an exit AND a signal: \(status)
        """)
        #expect(!status.contains("diagnostic: exit=30"), """
        the signal number is being spelled as an exit status: \(status)
        """)
    }
}
//: @use-case:end dispatch.verdict.an_exit_status_becomes_a_state
