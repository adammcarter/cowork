//: @use-case:dispatch.invocation.the_executable_travels_with_the_arguments
import Foundation
import Testing

/// The journey for `dispatch.invocation.the_executable_travels_with_the_arguments`.
///
/// The row claims an invocation names the programme its row named. It exists
/// because that once stopped being true and nothing noticed: the executable
/// was dropped on the way to the spawn, and every test around it went on
/// passing because none of them ever launched anything.
///
/// Proving it needs a real process for exactly that reason. The only witness
/// that the right programme ran is the programme itself, so the two rows here
/// differ ONLY in their executable — same arguments, same delivery, same
/// everything — and each programme says which one it is. A build that lost the
/// executable, or took it from somewhere other than the row, cannot tell these
/// two dispatches apart.
///
/// The third case is the same claim seen from the failure side: a row naming a
/// programme that is not there must be refused against THAT path. A path
/// quietly replaced by a working default would produce a dispatch that runs
/// and a user who never learns their row was ignored.
@Suite
struct TheExecutableTravelsWithTheArgumentsJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// A programme rather than a script handed to an interpreter: the row's
    /// `executable` is the thing under test, so it has to be the thing that
    /// runs.
    private func programme(_ name: String, saying marker: String) throws -> String {
        let path = stage.path(name)
        try """
        #!/bin/sh
        printf '%s' '\(marker)'
        """.write(toFile: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        return path
    }

    private func rows(_ declarations: [(name: String, executable: String)]) throws
        -> [String: String]
    {
        try stage.configured(declarations.map { declaration in
            """
            [cli.\(declaration.name)]
            executable = "\(declaration.executable)"
            args = ["{task}"]
            task_delivery = "argv"

            """
        }.joined())
    }

    private func dispatching(to backend: String, configured: [String: String])
        throws -> (dispatch: [String: Any], ending: [String: Any])
    {
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "identify yourself", "backend": backend,
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: configured)
        return (try #require(replies[2]), replies[3] ?? [:])
    }

    @Test func `two rows differing only in their executable run different programmes`() throws {
        let configured = try rows([
            (name: "first", executable: try programme("first-programme", saying: "I am the first")),
            (name: "second",
             executable: try programme("second-programme", saying: "I am the second")),
        ])

        let one = try dispatching(to: "first", configured: configured)
        let other = try dispatching(to: "second", configured: configured)

        #expect(spokenOnStdout(one.ending.text) == "I am the first")
        #expect(spokenOnStdout(other.ending.text) == "I am the second")
    }

    @Test func `a row naming a programme that is not there is refused against that path`()
        throws
    {
        let absent = stage.path("no-such-programme")
        let attempt = try dispatching(to: "missing",
                                      configured: try rows([(name: "missing",
                                                             executable: absent)]))

        #expect(attempt.dispatch.isError, "an invocation nobody can launch is not one")
        #expect(attempt.dispatch.text.contains(absent),
                "named as the row wrote it, so the user can see which line to fix")
    }
}
//: @use-case:end dispatch.invocation.the_executable_travels_with_the_arguments
