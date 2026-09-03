//: @use-case:dispatch.invocation.the_task_replaces_a_whole_argument_or_nothing
import Foundation
import Testing

/// The journey for `dispatch.invocation.the_task_replaces_a_whole_argument_or_nothing`.
///
/// The row claims substitution is whole-element or nothing: an argument that
/// IS the token becomes the task, and an argument that merely contains it is
/// left exactly as written. That is what fixes the shape of the argument array
/// before any task is seen, and it is why a task cannot add an argument or
/// become a command.
///
/// Proving it needs a real process because the claim is about the array a
/// `posix_spawn` was handed. A worker is the only witness to that array — it
/// can count its own arguments and read each one back — and counting is what
/// separates a task that gained an argument from a task that was rewritten.
/// Both would look merely "wrong" in a return value.
///
/// The backend is deliberately built with the token in three places: alone, as
/// part of a longer flag, and with text after it. One row therefore answers
/// the whole rule, and an implementation that substituted anywhere in a string
/// fails here on the arguments either side rather than on the middle one.
@Suite
struct TheTaskReplacesAWholeArgumentJourney {
    private let stage: JourneyStage

    /// Conspicuous, and the only thing any of these tasks could do if one
    /// escaped its argument. Nothing here removes anything: the point is to
    /// notice an escape, not to stage one.
    private static let canary = "/tmp/cowork-must-not-exist"

    init() throws {
        stage = try JourneyStage()
    }

    /// A row whose argument list surrounds the token with arguments that look
    /// like it without being it.
    private func reporting() throws -> [String: String] {
        let worker = try stage.script("reporting", """
        printf 'count=%s\\n' "$#" >&2
        printf 'before=[%s]\\n' "$1" >&2
        printf 'after=[%s]\\n' "$3" >&2
        printf '%s' "$2"
        """)
        return try stage.configured("""
        [cli.substituting]
        executable = "/bin/sh"
        args = ["\(worker)", "--prefix={task}", "{task}", "{task}-suffix"]
        task_delivery = "argv"

        """)
    }

    @Test(arguments: [
        "--help",
        "-rf /",
        "$(touch /tmp/cowork-must-not-exist)",
        "  leading and trailing  ",
        "first line\nsecond line",
        "quotes ' and \" and \\ backslash",
        "λ 日本語 🙂 combining é",
        "{task}",
    ])
    func `a task of any shape occupies exactly one argument`(task: String) throws {
        #expect(!FileManager.default.fileExists(atPath: Self.canary),
                "the canary was already there before this journey ran; it proves nothing now")

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": task, "backend": "substituting", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: try reporting())

        let status = try #require(replies[3]).text
        #expect(spokenOnStdout(status) == task, "byte for byte, in the one place it belongs")
        #expect(status.contains("count=3"),
                "three arguments were declared and three arrived; no boundary moved")
        #expect(status.contains("before=[--prefix={task}]"),
                "an argument containing the token is left verbatim")
        #expect(status.contains("after=[{task}-suffix]"),
                "and so is one with text after it")
        #expect(!FileManager.default.fileExists(atPath: Self.canary),
                "no shell ever saw the task")
    }
}
//: @use-case:end dispatch.invocation.the_task_replaces_a_whole_argument_or_nothing
