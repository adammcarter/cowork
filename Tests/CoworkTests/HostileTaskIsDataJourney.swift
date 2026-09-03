//: @use-case:dispatch.start.a_hostile_task_is_one_argument_and_never_a_command
import Foundation
import Testing

/// The journey for `dispatch.start.a_hostile_task_is_one_argument_and_never_a_command`.
///
/// The row claims task text is DATA. Whatever an orchestrator relays — and it
/// often relays text it did not author — the task arrives as exactly one
/// argument, byte for byte, and cannot become a second argument, a flag, or
/// anything a shell interprets.
///
/// A stub cannot answer this. The claim is about the argument array a real
/// `posix_spawn` was handed, and the failure it guards against is a task that
/// quietly ran as a command — which leaves no trace in a return value and every
/// trace in the filesystem. So the worker reports both what it received and how
/// many arguments it received, and a canary file stands where an escaped task
/// would land.
@Suite
struct HostileTaskIsDataJourney {
    private let stage: JourneyStage

    /// Conspicuous, and creating it is the only thing any of these tasks could
    /// do if they escaped. Nothing here deletes or overwrites anything: the
    /// point is to notice an escape, not to demonstrate one.
    private static let canary = "/tmp/cowork-must-not-exist"

    init() throws {
        stage = try JourneyStage()
    }

    @Test(arguments: [
        "; touch /tmp/cowork-must-not-exist",
        "$(touch /tmp/cowork-must-not-exist)",
        "`touch /tmp/cowork-must-not-exist`",
        #"x" ; touch /tmp/cowork-must-not-exist ; echo ""#,
        "&& touch /tmp/cowork-must-not-exist",
        "--output=/tmp/cowork-must-not-exist",
        "-rf --force --yes",
        "* ? [a-z] ~ $HOME ${PATH}",
        "first line\nsecond line\ttabbed",
        "'single' \"double\" \\backslash",
    ])
    func `a task shaped like a command arrives as one argument of data`(task: String) throws {
        #expect(!FileManager.default.fileExists(atPath: Self.canary),
                "the canary was already there before this journey ran; it proves nothing now")

        // The worker reports its argument count on stderr and the task itself
        // on stdout, so a task that gained an argument and a task that was
        // rewritten are told apart rather than both reading as "wrong".
        let environment = try stage.configured(
            stage.backend("echoing", running: try stage.script("echoing", """
            printf 'args=%s' "$#" >&2
            printf '%s' "$1"
            """)))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": task, "backend": "echoing", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)

        let status = try #require(replies[3]).text
        #expect(spokenOnStdout(status) == task, "byte for byte, exactly as it was given")
        #expect(status.contains("args=1"), "one argument; no boundary moved")
        #expect(!FileManager.default.fileExists(atPath: Self.canary),
                "no shell interpreted the task — nothing ran that was not the worker")
    }

    /// The half of the rule every fixture above is blind to.
    ///
    /// `{task}` substitutes WHOLE-ELEMENT: an argument that merely CONTAINS the
    /// token is left verbatim and never expanded. Every row `JourneyStage`
    /// builds declares `args = ["<script>", "{task}"]`, where the token IS the
    /// whole element — and substring substitution is byte-identical on that
    /// input. So the arms above stage the one configuration under which the rule
    /// cannot be told apart from its violation.
    ///
    /// Entangling the token is what separates them. A build that substituted
    /// substrings would grow the caller's bytes INSIDE a declared argument —
    /// the caller's text entering a flag the operator wrote, which is the exact
    /// thing whole-element substitution exists to prevent. The row must still
    /// declare a bare `{task}` somewhere or it is refused at load, so both
    /// spellings appear here and the worker reports each separately.
    @Test func `an argument that merely contains the token is left verbatim`() throws {
        #expect(!FileManager.default.fileExists(atPath: Self.canary),
                "the canary was already there before this journey ran; it proves nothing now")

        let task = "; touch /tmp/cowork-must-not-exist"
        let worker = try stage.script("entangled", """
        printf 'args=%s' "$#" >&2
        printf 'one=%s|two=%s' "$1" "$2"
        """)
        let environment = try stage.configured("""
        [cli.entangled]
        executable = "/bin/sh"
        args = ["\(worker)", "--prompt={task}", "{task}"]
        task_delivery = "argv"

        """)

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": task, "backend": "entangled", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)

        let status = try #require(replies[3]).text
        #expect(status.contains("args=2"), """
        the entangled argument and the bare token did not both arrive as their own argument: \
        \(status)
        """)
        #expect(spokenOnStdout(status) == "one=--prompt={task}|two=\(task)", """
        the declared argument did not reach the worker verbatim. `--prompt={task}` is the \
        operator's own text and the token inside it is not a substitution site; expanding it \
        puts the caller's bytes inside a flag the caller never named: \(spokenOnStdout(status))
        """)
        #expect(!FileManager.default.fileExists(atPath: Self.canary),
                "no shell interpreted the task — nothing ran that was not the worker")
    }
}
//: @use-case:end dispatch.start.a_hostile_task_is_one_argument_and_never_a_command
