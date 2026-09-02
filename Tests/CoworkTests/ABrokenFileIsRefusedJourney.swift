//: @use-case:dispatch.configuration.a_broken_file_is_refused_rather_than_guessed_at
import Foundation
import Testing

/// The journey for
/// `dispatch.configuration.a_broken_file_is_refused_rather_than_guessed_at`.
///
/// The row claims a configuration cowork cannot read stops it starting, rather
/// than quietly meaning something its author never wrote. Every fault below is
/// one that has a plausible wrong answer: a duplicate table could be merged, a
/// duplicate key could take the last value, an unreadable line could be
/// skipped, an unknown verdict rule could fall back to the exit code, a
/// literal secret could simply be used. Each of those loads perfectly and each
/// leaves the user running a configuration they did not write.
///
/// Proving it needs a real process because the refusal happens BEFORE anything
/// is served, and "before" is the whole claim. A reader tested in isolation
/// can only show that a function threw; only the built executable can show
/// that no tool was ever offered on top of a file cowork could not read — and
/// that is the difference between refusing a configuration and starting a
/// narrower server without saying so.
///
/// What the refusal SAYS — the table and key to fix — travels on standard
/// error, which the shared client discards. This suite therefore proves the
/// refusal and not its wording; the wording is pinned by `ConfigurationFileTests`.
@Suite
struct ABrokenFileIsRefusedJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// What happened when a client tried to open a session against this file.
    private func serving(_ configuration: String) throws -> [Int: [String: Any]] {
        let file = stage.path("configuration-\(UUID().uuidString).toml")
        try configuration.write(toFile: file, atomically: true, encoding: .utf8)
        return try ask([.initialize],
                       environment: ["COWORK_CONFIG": file,
                                     "COWORK_RECORDS": stage.path("dispatches")])
    }

    /// The same file with nothing wrong with it. Without this the suite could
    /// pass while cowork refused every configuration ever written, including
    /// the good ones.
    ///
    /// `cli.frugal` names its credential ONCE — no `credential_env` beside it —
    /// because the shortest correct row is the one a refusal above recommends,
    /// and a build that refused it would be sending users to a form it does not
    /// accept.
    @Test func `a file with nothing wrong with it is served`() throws {
        let replies = try serving("""
        [cli.honest]
        executable = "/bin/sh"
        args = ["-c", "true", "{task}"]
        task_delivery = "argv"
        verdict = "exit_code"

        [cli.frugal]
        executable = "/bin/sh"
        args = ["-c", "true", "{task}"]
        task_delivery = "argv"
        verdict = "exit_code"
        credential = "env:SOME_API_KEY"

        [provider.local]
        base_url = "http://127.0.0.1:8062"
        kind = "openai_compatible"
        credential = "env:SOME_API_KEY"

        """)

        #expect(replies[1] != nil, "a handshake answered means the file loaded and service began")
    }

    @Test(arguments: [
        // A file that says two things about one backend. Merging would choose
        // one of them silently, and the user could not tell which.
        ("a duplicate table", """
        [cli.one]
        executable = "/bin/sh"
        args = ["{task}"]
        task_delivery = "argv"

        [cli.one]
        executable = "/bin/echo"
        args = ["{task}"]
        task_delivery = "argv"

        """),
        // The same question one level down.
        ("a duplicate key", """
        [cli.one]
        executable = "/bin/sh"
        executable = "/bin/echo"
        args = ["{task}"]
        task_delivery = "argv"

        """),
        ("an unterminated string", """
        [cli.one]
        executable = "/bin/sh
        args = ["{task}"]
        task_delivery = "argv"

        """),
        // Read leniently this would become a single-element argument list, and
        // the worker would be launched with a command line nobody wrote.
        ("a value shape the reader does not read", """
        [cli.one]
        executable = "/bin/sh"
        args = "{task}"
        task_delivery = "argv"

        """),
        // ADR 001 clause 4. Configuration that can define failure as success is
        // configuration that can lie, so a rule cowork has not reviewed is
        // refused rather than approximated by the nearest one.
        ("a verdict rule that is not a reviewed one", """
        [cli.one]
        executable = "/bin/sh"
        args = ["{task}"]
        task_delivery = "argv"
        verdict = "always_succeeded"

        """),
        ("a dialect that does not exist", """
        [provider.invented]
        base_url = "http://127.0.0.1:8062"
        kind = "telepathy"

        """),
        // ADR 008 clause 8, and the plausible wrong answer is the one this
        // build shipped for months: give it the OpenAI-compatible shape,
        // because most rows are. The dialect selects the request path, the auth
        // shape, the discovery shape and the response parser TOGETHER — so a
        // row pointed at an Anthropic host with `kind` forgotten loads
        // perfectly and sends the user's API key as a bearer token to somebody
        // else's resource, which reads as a provider error.
        ("a provider that names no dialect at all", """
        [provider.silent]
        base_url = "https://api.anthropic.com"

        """),
        // ADR 006 clause 1, and the reason a configuration file stays safe to
        // commit: a secret here is refused rather than used.
        ("a credential that is the secret itself", """
        [provider.local]
        base_url = "https://api.example.com"
        kind = "openai_compatible"
        credential = "sk-journey-literal-secret-value"

        """),
        // THE SAME RULE, THROUGH THE OTHER DOOR. The arm above and the two
        // below carry the identical secret in the identical table, and until
        // now only the first of the three stopped the load — `base_url` was
        // checked for presence and string-ness and nothing else, so a key
        // written into the URL was stored and then put on every request.
        //
        // ADR 008 clause 6 names both shapes: "User-info components and
        // credential query parameters are refused." The reason is `credential`'s
        // reason unchanged — a config file is copied, diffed, pasted into
        // issues and committed — and that reason never asked which key the
        // secret was written under.
        ("a base_url carrying the secret in its userinfo", """
        [provider.local]
        base_url = "https://user:sk-journey-literal-secret-value@api.example.com/v1"
        kind = "openai_compatible"

        """),
        ("a base_url carrying the secret in a query parameter", """
        [provider.local]
        base_url = "https://api.example.com/v1?api_key=sk-journey-literal-secret-value"
        kind = "openai_compatible"

        """),
        // THE THIRD DOOR, and the one a real configuration walked through.
        // Measured 2026-09-02 in a live `~/.cowork/config.toml`: the secret was
        // not in `credential` and not in a URL, it was a `[cli.*.env]` entry in
        // plaintext, and cowork loaded it and handed it to the worker. Refused
        // on the KEY'S NAME, so no judgement about the value can be one a user
        // cannot predict.
        ("a secret written into a row's environment table", """
        [cli.one]
        executable = "/bin/sh"
        args = ["{task}"]
        task_delivery = "argv"

        [cli.one.env]
        CURSOR_API_KEY = "sk-journey-literal-secret-value"

        """),
        // A row that would launch a worker with no task at all, and then report
        // whatever it printed as the answer to work it was never given.
        ("a row with nowhere to put the task", """
        [cli.one]
        executable = "/bin/sh"
        args = ["-c", "true"]
        task_delivery = "argv"

        """),
        // THE SAME FAULT WEARING THE TOKEN'S CLOTHES, and the case above cannot
        // see it. Substitution is exact: `arguments.map { $0 == taskToken ? task
        // : $0 }` replaces an argument that IS `{task}` and never one that
        // merely contains it. So every row below has nowhere to put the task
        // exactly as `["-c", "true"]` does — the difference is only that a
        // reader checking for the token as a SUBSTRING would be satisfied, load
        // the row, and launch a worker whose command line carries the literal
        // characters `{task}` and no task at all.
        //
        // This is the spelling a person actually writes, which is what makes it
        // worth refusing rather than merely possible to refuse: `--prompt={task}`
        // is how most CLIs take a flag value, and getting it wrong here produces
        // a worker that runs, exits 0, and answers a question nobody asked.
        ("the token inside a flag rather than as its own argument", """
        [cli.one]
        executable = "/bin/sh"
        args = ["-c", "--prompt={task}"]
        task_delivery = "argv"

        """),
        ("the token with something appended to it", """
        [cli.one]
        executable = "/bin/sh"
        args = ["{task}-and-then-some"]
        task_delivery = "argv"

        """),
        ("the token with something in front of it", """
        [cli.one]
        executable = "/bin/sh"
        args = ["please-run:{task}"]
        task_delivery = "argv"

        """),
    ])
    func `a file cowork cannot read stops it serving anything`(
        fault: String, configuration: String
    ) throws {
        let replies = try serving(configuration)

        #expect(replies.isEmpty,
                "\(fault) was read as something rather than refused — the server started")
    }
}
//: @use-case:end dispatch.configuration.a_broken_file_is_refused_rather_than_guessed_at
