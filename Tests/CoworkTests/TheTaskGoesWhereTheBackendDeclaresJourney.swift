//: @use-case:dispatch.invocation.the_task_is_carried_where_the_backend_declares
import Foundation
import Testing

/// The journey for `dispatch.invocation.the_task_is_carried_where_the_backend_declares`.
///
/// The row claims one tool works against agents whose command lines have
/// nothing in common: a backend that wants its prompt in argv gets it there,
/// one that reads stdin gets it there, and neither gets it twice.
///
/// Proving it needs a real process because "and nothing on stdin" is only
/// observable from inside the worker. A backend handed the task in argv must
/// still find its own stdin at end-of-file — an implementation that left the
/// pipe open with nothing coming would hang every worker that reads it, and no
/// value returned anywhere would show that.
///
/// Delivering twice is the other half, and it is the plausible mistake: an
/// implementation that substitutes the token unconditionally sends a stdin
/// backend its task in both places, and a real agent then reads a prompt it
/// was already given. The stdin row here therefore keeps the token among its
/// arguments, where it must survive as literal text.
@Suite
struct TheTaskGoesWhereTheBackendDeclaresJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private let task = "summarise the release notes"

    /// Both shapes in one file, because the row is about them differing while
    /// the caller does the same thing.
    private func bothShapes() throws -> [String: String] {
        let inArgv = try stage.script("in-argv", """
        printf 'arg=[%s]\\n' "$1"
        printf 'stdin=['
        cat
        printf ']'
        """)
        let onStdin = try stage.script("on-stdin", """
        printf 'argone=[%s] argtwo=[%s]\\n' "$1" "$2"
        printf 'stdin=['
        cat
        printf ']'
        """)
        return try stage.configured("""
        [cli.arguing]
        executable = "/bin/sh"
        args = ["\(inArgv)", "{task}"]
        task_delivery = "argv"

        [cli.reading]
        executable = "/bin/sh"
        args = ["\(onStdin)", "{task}", "--verbose"]
        task_delivery = "stdin_raw"

        """)
    }

    private func whatTheWorkerSaw(_ backend: String) throws -> String {
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": task, "backend": backend, "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: try bothShapes())
        return spokenOnStdout(try #require(replies[3]).text)
    }

    @Test func `a backend taking its task in argv finds its stdin already ended`() throws {
        let seen = try whatTheWorkerSaw("arguing")

        #expect(seen.contains("arg=[\(task)]"))
        #expect(seen.contains("stdin=[]"),
                "nothing was written, and the worker still reached the end of it")
    }

    @Test func `a backend reading stdin gets the task there and its arguments as declared`()
        throws
    {
        let seen = try whatTheWorkerSaw("reading")

        #expect(seen.contains("stdin=[\(task)]"))
        #expect(seen.contains("argone=[{task}] argtwo=[--verbose]"),
                "the arguments are the row's own; the token is not a placeholder here")
        #expect(!seen.contains("argone=[\(task)]"),
                "delivered once — a second copy in argv is a prompt the agent reads twice")
    }
}
//: @use-case:end dispatch.invocation.the_task_is_carried_where_the_backend_declares
