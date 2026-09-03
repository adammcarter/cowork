//: @use-case:dispatch.containment.a_worker_gets_what_cowork_gave_it_and_nothing_else
import Foundation
import Testing

/// The journey for `dispatch.containment.a_worker_gets_what_cowork_gave_it_and_nothing_else`.
///
/// The row claims a worker is born with an environment cowork CONSTRUCTED, not
/// the one cowork happened to be started in. That is a claim about a real
/// `execve`: the only honest way to read a child's environment is to ask the
/// child, so the worker here is `env` and the evidence is its own output.
///
/// The worker is `/bin/sh`, deliberately. `/usr/bin/python3` on macOS is a
/// shim that runs `xcrun` and adds `SDKROOT`, `CPATH` and `LIBRARY_PATH` of its
/// own — an earlier run of this behaviour read those as variables that had
/// leaked through, and they had not. A shell adds nothing.
///
/// The pollution is the ordinary case rather than an exotic one: a developer's
/// shell exports an agent socket and a cloud key as a matter of course, and
/// inheriting them is how a task that was never given a secret ends up able to
/// use one.
@Suite
struct ConstructedChildEnvironmentJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// One string in every leaked value, so a single assertion covers all of
    /// them and a new one added later cannot slip past a list.
    private let leak = "cowork-journey-must-not-reach-the-worker"

    private func reportingEnvironment() throws -> [String: String] {
        try stage.configured(
            stage.backend("reporter", running: try stage.script("reporter", "env")))
    }

    private func whatTheWorkerGot(_ environment: [String: String],
                                  inheriting: Bool = true) throws -> String {
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "say what you were given", "backend": "reporter",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment, inheriting: inheriting)
        return spokenOnStdout(try #require(replies[3]).text)
    }

    @Test func `a polluted shell reaches cowork and stops there`() throws {
        var environment = try reportingEnvironment()
        environment["AWS_SECRET_ACCESS_KEY"] = "\(leak)-cloud-key"
        environment["SSH_AUTH_SOCK"] = "/tmp/\(leak)-agent.sock"
        environment["ITERM_SESSION_ID"] = "\(leak)-session"
        // Prepended rather than replacing it, so cowork itself still runs. What
        // matters is that the head of this path is not on the worker's.
        environment["PATH"] = "/tmp/\(leak)-bin:"
            + (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin")

        let given = try whatTheWorkerGot(environment)

        #expect(!given.contains(leak),
                "not the cloud key, not the agent socket, not the session identifier")
        #expect(!given.contains("AWS_SECRET_ACCESS_KEY"))
        #expect(!given.contains("SSH_AUTH_SOCK"))
        #expect(!given.contains("ITERM_SESSION_ID"))
        #expect(given.contains("PATH=/usr/bin:/bin:/usr/sbin:/sbin"),
                "cowork's own reviewed path decides which program a name resolves to")
        for account in ["HOME=", "USER=", "LANG="] {
            #expect(given.contains(account), "the account's own values still travel")
        }
    }

    @Test func `a worker started from an almost-empty environment still gets a coherent one`()
        throws
    {
        // How a daemon is launched. A worker with no HOME behaves in ways
        // nobody configured, so the allow-list falls back rather than passing
        // an absent value through as an absent one.
        let given = try whatTheWorkerGot(try reportingEnvironment(), inheriting: false)

        for account in ["HOME=/", "USER=", "LANG="] {
            #expect(given.contains(account), "\(account) is present and not empty")
        }
        #expect(given.contains("PATH=/usr/bin:/bin:/usr/sbin:/sbin"))
    }
}
//: @use-case:end dispatch.containment.a_worker_gets_what_cowork_gave_it_and_nothing_else
