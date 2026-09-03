//: @use-case:dispatch.containment.a_row_cannot_change_what_runs_or_who_it_runs_as
import CoworkKit
import Foundation
import Testing

/// The shell-startup variables ADR 006 clause 6 names in as many words, spliced
/// into BOTH locks below so the two lists cannot drift apart.
///
/// Every one of these decides what code a shell runs before it reaches the
/// command it was given, and a worker runs shells constantly — cowork launches
/// several of these very backends through `/bin/sh`, and an agent CLI shells out
/// for every command it is asked to run. `BASH_ENV` alone is sourced by every
/// non-interactive bash on the machine.
///
/// `BASH_FUNC_ls` is here for the prefix rather than for itself: bash honours an
/// exported function under `BASH_FUNC_ls%%`, which is the second lock's arm
/// below, and a bare TOML key cannot carry `%`.
private let shellStartupKeys = [
    "BASH_ENV", "ENV", "ZDOTDIR", "SHELL", "IFS", "CDPATH",
    "SHELLOPTS", "BASHOPTS", "PS4", "PROMPT_COMMAND", "BASH_FUNC_ls",
]

private let firstLockKeys = ["PATH", "HOME", "USER", "LANG",
                             "DYLD_INSERT_LIBRARIES", "LD_PRELOAD", "COWORK_DISPATCH_ID"]
    + shellStartupKeys

private let secondLockKeys = ["PATH", "HOME", "USER", "LANG",
                              "DYLD_INSERT_LIBRARIES", "LD_PRELOAD",
                              ChildEnvironment.dispatchMark, ChildEnvironment.rootMark]
    + shellStartupKeys + ["BASH_FUNC_ls%%"]

/// The journey for `dispatch.containment.a_row_cannot_change_what_runs_or_who_it_runs_as`.
///
/// A backend row is meant to say which model an agent should use, not which
/// programme runs or whose account it runs as. The defect: a row could set
/// `DYLD_INSERT_LIBRARIES`, which loads code of the author's choosing into the
/// worker before the worker's own code — so a line that looks like
/// configuration is really an execution decision.
///
/// The refusal happens when the FILE IS READ, and that is why this needs the
/// real executable rather than a call to the loader. Cowork reads its
/// configuration before it serves a single tool, so a file with such a line in
/// it produces a server that never answers at all — a caller sees the refusal
/// where the person who wrote the line will, rather than at some later dispatch.
///
/// Every payload here names `/tmp/cowork-must-not-exist`. It is asserted absent
/// before and after, so a row that DID take effect would be visible rather than
/// merely unproven.
@Suite
struct AConfiguredRowCannotChangeWhatRunsJourney {
    private let stage: JourneyStage
    private let canary = "/tmp/cowork-must-not-exist"

    init() throws {
        stage = try JourneyStage()
    }

    /// A backend that prints its own environment, declaring `entries`.
    private func reporter(declaring entries: [String: String]) throws -> [String: String] {
        let script = try stage.script("reporter", "env")
        var row = """
        [cli.reporter]
        executable = "/bin/sh"
        args = ["\(script)", "{task}"]
        task_delivery = "argv"

        [cli.reporter.env]

        """
        for (key, value) in entries.sorted(by: { $0.key < $1.key }) {
            row += "\(key) = \"\(value)\"\n"
        }
        return try stage.configured(row)
    }

    private func whatTheWorkerGot(_ environment: [String: String]) throws -> String {
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "say what you were given", "backend": "reporter",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        return spokenOnStdout(try #require(replies[3]).text)
    }

    @Test func `an ordinary entry reaches the worker, because that is what the key is for`()
        throws
    {
        let given = try whatTheWorkerGot(try reporter(declaring: [
            "ANTHROPIC_MODEL": "a-model-somebody-chose",
            "TOOLCHAIN": "a-toolchain-somebody-chose",
        ]))

        #expect(given.contains("ANTHROPIC_MODEL=a-model-somebody-chose"))
        #expect(given.contains("TOOLCHAIN=a-toolchain-somebody-chose"))
    }

    @Test(arguments: firstLockKeys)
    func `a key that decides what runs is refused before anything is served`(key: String)
        throws
    {
        #expect(!FileManager.default.fileExists(atPath: canary))

        let outcome = try run([.initialize, .initialized],
                              environment: try reporter(declaring: [key: canary]))

        #expect(outcome.replies.isEmpty,
                "a configuration cowork will not stand behind is not one it serves from")
        // The status, not merely the silence: it says the file was refused
        // rather than that the server fell over for some other reason, which is
        // the difference between this journey proving something and proving
        // that cowork can fail.
        #expect(outcome.exitStatus == 78, "EX_CONFIG — the configuration is what was wrong")
        #expect(!FileManager.default.fileExists(atPath: canary),
                "and nothing acted on the line on the way to refusing it")
    }

    @Test func `a key that merely begins with a protected one's name is not that key`() throws {
        // The over-strict failure this guards against: refusing `HOMEBREW_PREFIX`
        // because it starts with `HOME` would take a legitimate setting away
        // from the person configuring it, for no gain at all.
        // `ENV` is three letters long, so the shell-startup names raise the cost
        // of getting this wrong: protecting them by prefix rather than exactly
        // would take `ENVIRONMENT` — and every `ENVOY_*` — away from whoever
        // configured it.
        let given = try whatTheWorkerGot(try reporter(declaring: [
            "HOMEBREW_PREFIX": "/opt/somewhere",
            "PATHOLOGY": "a-word-that-is-not-PATH",
            "LDAP_SERVER": "not-a-loader-variable",
            "COWORKING": "not-cowork-s-own-namespace",
            "ENVIRONMENT": "a-word-that-is-not-ENV",
            "SHELLCHECK_OPTS": "not-the-SHELL-variable",
            "BASH_ENV_FILE": "not-BASH_ENV-itself",
        ]))

        #expect(given.contains("HOMEBREW_PREFIX=/opt/somewhere"))
        #expect(given.contains("PATHOLOGY=a-word-that-is-not-PATH"))
        #expect(given.contains("LDAP_SERVER=not-a-loader-variable"))
        #expect(given.contains("COWORKING=not-cowork-s-own-namespace"))
        #expect(given.contains("ENVIRONMENT=a-word-that-is-not-ENV"))
        #expect(given.contains("SHELLCHECK_OPTS=not-the-SHELL-variable"))
        #expect(given.contains("BASH_ENV_FILE=not-BASH_ENV-itself"))
    }

    // MARK: The second lock

    /// THE ARMS ABOVE ALL PROVE THE FIRST LOCK, AND THERE ARE TWO.
    ///
    /// `Configuration` refuses a protected key when the file is read, and
    /// `ChildEnvironment.built` filters it again when the environment is
    /// assembled — `Invocation.overriding` names both in as many words:
    /// *"refused at config load and filtered again at environment-build time"*.
    /// Because the first lock refuses the file outright, no configuration
    /// carrying such a key ever reaches the second, so every arm above is
    /// satisfied whether the second lock is there or not. Deleting its filter
    /// leaves this whole suite green.
    ///
    /// That is exactly the situation the second lock exists for. It is not
    /// redundancy for its own sake: `built` is the ONE seam every spawn passes
    /// through (`Guardian` calls it for the real launch), and its own comment
    /// says it is there "so a route that skipped that check cannot arrive here
    /// and quietly win". A test that can only reach it through the first lock
    /// cannot say anything about it, so this arm calls it directly. There is no
    /// product route to drive instead — that is the property being relied on,
    /// and relying on it is the reason the lock has to hold on its own.
    ///
    /// `from:` is passed explicitly because the function offers it for this
    /// reason: the rule is then about the code, not about the machine.
    @Test(arguments: secondLockKeys)
    func `a protected key a row declared never reaches the worker's environment`(key: String)
        throws
    {
        #expect(!FileManager.default.fileExists(atPath: canary))
        let host = ["HOME": "/the/host/home", "USER": "the-host-user", "LANG": "en_GB.UTF-8"]

        let environment = ChildEnvironment.built(declaring: [key: canary], from: host)

        #expect(environment[key] != canary, """
        a row declaring `\(key)` had it applied to the worker's environment. That is not \
        configuration: it decides which program runs, whose account it runs as, or what is \
        loaded into the process before its own code.
        """)
        // Naming what the value must be instead, so this cannot be satisfied by
        // the key merely going missing along with everything else.
        switch key {
        case "PATH":
            #expect(environment["PATH"] == "/usr/bin:/bin:/usr/sbin:/sbin",
                    "cowork's reviewed PATH, not the host's and not the row's")
        case "HOME", "USER", "LANG":
            #expect(environment[key] == host[key],
                    "the allow-listed host value survives a row trying to displace it")
        default:
            #expect(environment[key] == nil, """
            `\(key)` is not on the allow-list and no row may introduce it, so it belongs \
            nowhere in a worker's environment at all
            """)
        }
        #expect(!FileManager.default.fileExists(atPath: canary))
    }

    @Test func `an ordinary key still arrives when it sits beside a protected one`() throws {
        // The other half of the filter, and the reason it is a filter rather
        // than a refusal at this layer: one bad key must not cost the row its
        // legitimate settings.
        let environment = ChildEnvironment.built(
            declaring: ["PATH": canary, "ANTHROPIC_MODEL": "a-model-somebody-chose"],
            from: ["HOME": "/the/host/home", "USER": "the-host-user", "LANG": "en_GB.UTF-8"])

        #expect(environment["ANTHROPIC_MODEL"] == "a-model-somebody-chose")
        #expect(environment["PATH"] == "/usr/bin:/bin:/usr/sbin:/sbin")
    }
}
//: @use-case:end dispatch.containment.a_row_cannot_change_what_runs_or_who_it_runs_as
