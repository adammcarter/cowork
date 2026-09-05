//: @use-case:dispatch.configuration.nothing_in_the_file_is_quietly_passed_over
@testable import CoworkKit
import Foundation
import Testing

/// The whole file: every row, every key, and the proof that nothing in it is
/// quietly dropped.
///
/// `examples/config.toml` is the legacy file verbatim and it is the
/// specification. The reader is written from scratch; the file is the fixture
/// throughout, so if it reads that and produces the right invocations, the
/// format was carried over faithfully however few lines sit behind it.
@Suite
struct ConfigurationTests {

    private func read(_ text: String) throws -> Configuration {
        try Configuration.read(try CoworkTOML.read(text))
    }

    // MARK: The ceiling a row asks for — ADR 019

    @Test func `a row's own ceiling reaches the backend`() throws {
        // Without this there is no ceiling at all: a time limit is opt-in, so
        // this key is the only way any dispatch is ever bounded (ADR 019
        // clause 9 — explicit limits outrank defaults, and there are no
        // defaults left for one to outrank).
        let file = try read("""
        [cli.brisk]
        executable = "/bin/sh"
        args = ["-c", "work"]
        task_delivery = "stdin_raw"
        timeout_seconds = 90
        """)

        #expect(file.backends["brisk"]?.bound == ExecutionBound(total: .seconds(90)))
        #expect(!file.unimplemented.contains(.key(table: "cli.brisk", named: "timeout_seconds")),
                "a key this build now acts on must stop being reported as unbuilt")
    }

    @Test func `a row that names no ceiling has none`() throws {
        let file = try read("""
        [cli.quiet]
        executable = "/bin/sh"
        args = ["-c", "work"]
        task_delivery = "stdin_raw"
        """)

        // The TOTAL, not the whole bound. `== .unbounded` would compare the row
        // against whatever that constant happens to hold, so putting an hour
        // back inside it would leave this assertion green — a test that agrees
        // with the defect it exists to catch.
        #expect(file.backends["quiet"]?.bound.total == nil, """
        a row that said nothing about time was given a ceiling anyway. A time \
        limit is opt-in: `timeout_seconds` or nothing.
        """)
        #expect(file.backends["quiet"]?.bound.grace == .seconds(2),
                "and it still gets a window to stop cleanly in, which is not a bound on work")
    }

    @Test(arguments: [0, -1])
    func `a ceiling that bounds nothing is refused where it was written`(seconds: Int) throws {
        // ADR 019 clause 9. Zero and negative are refused at load, not quietly
        // clamped: a user who wrote one meant something, and cowork guessing
        // which would be a limit nobody chose.
        #expect(throws: (any Error).self) {
            try read("""
            [cli.wrong]
            executable = "/bin/sh"
            args = ["-c", "work"]
            task_delivery = "stdin_raw"
            timeout_seconds = \(seconds)
            """)
        }
    }

    // MARK: The real file — the specification

    @Test func `reads the real example configuration end to end`() throws {
        let file = try Configuration.read(contentsOf: DescriptorTests.exampleConfigPath)

        #expect(file.backends.keys.sorted() == ["claude", "codex", "grok", "opencode", "opencode-multi"],
                "a reviewed delivery is admitted as a backend, never hidden as unbuilt")
        #expect(file.providers.keys.sorted() == ["anthropic", "local", "nvidia", "omlx"])
    }

    @Test func `a stream-json delivery is admitted while a misspelling is still refused`() throws {
        let admitted = try read("""
        [cli.stream-worker]
        executable = "/bin/worker"
        args = ["--stream"]
        task_delivery = "stdin_json_stream_user"
        output = "stream_json_result"
        verdict = "declared_result"
        """)

        #expect(admitted.backends["stream-worker"]?.taskDelivery == .stdinJSONStreamUser)
        #expect(admitted.unrunnableBackends["stream-worker"] == nil)
        #expect(!admitted.unimplemented.contains(
            .backend(named: "stream-worker", because: "task_delivery = stdin_json_stream_user")))
        #expect(throws: Configuration.Invalid.unknownTaskDelivery(table: "cli.typo",
                                                                     named: "stdin_json_stream_usr")) {
            try read("""
            [cli.typo]
            executable = "/bin/worker"
            args = ["--stream"]
            task_delivery = "stdin_json_stream_usr"
            """)
        }
    }

    // MARK: The document boundary — found by review

    // `roles` LEFT this list when ADR 013 clause 8 gave it a meaning: the table
    // that names which projects' own role directories the user has enabled. A
    // key moving from "refused" to "read" is a decision, so it does not move
    // alone — `reads the projects whose roles the user enabled` below is the
    // positive half, and the two arms after it keep the table as closed as
    // every other one.
    @Test(arguments: ["providers", "cl1", "profiles", "backend"])
    func `refuses a top-level table the format does not have`(key: String) {
        // The hole this whole scope claims to close, and it was open: without
        // this, `[providers]` or a misspelled `[cl1]` loads perfectly and does
        // nothing at all. Every strictness below it only applies inside tables
        // the reader already knew to look in.
        #expect(throws: Configuration.Invalid.unknownKey(table: "", key: key)) {
            try read("""
            [\(key).x]
            base_url = "https://api.example.com"
            """)
        }
    }

    @Test func `accepts a schema version line and reads nothing by it`() throws {
        // The package that replaces this one reads `schema = 1` first. This
        // build lets the line stand so one file serves both, and changes
        // nothing on its account.
        let configuration = try read("""
        schema = 1

        [cli.c]
        executable = "/bin/echo"
        args = ["{task}"]
        task_delivery = "argv"
        output = "raw"
        verdict = "exit_code"
        """)
        #expect(configuration.backends.keys.contains("c"))
    }

    @Test func `a schema version that is not an integer is refused by name`() {
        #expect(throws: Configuration.Invalid.wrongType(table: "", key: "schema", wanted: "an integer")) {
            try read("schema = \"1\"")
        }
    }

    @Test(arguments: ["profiels", "profile", "cli", "provider"])
    func `refuses a top-level key a project file may not carry`(key: String) {
        // Worse here than in the global file: a project's `profiels = []` read
        // as silence means "absent", which means every backend the user has.
        // A typo must never widen what a repository reaches.
        #expect(throws: Configuration.Invalid.unknownKey(table: "", key: key)) {
            try Configuration.selection(in: try CoworkTOML.read("\(key) = []"))
        }
    }

    // MARK: `[roles]` — which projects' own roles the user enabled (ADR 013 c8)

    @Test func `reads the projects whose roles the user enabled`() throws {
        let configuration = try read("""
        [roles]
        projects = ["/Users/me/repos/one", "/Users/me/repos/two"]
        """)

        #expect(configuration.trustedRoleProjects == ["/Users/me/repos/one",
                                                      "/Users/me/repos/two"])
    }

    @Test func `trusts no project at all when the file names none`() throws {
        #expect(try read("").trustedRoleProjects.isEmpty, """
        empty is the standing answer and the safe one: a repository full of role templates         reaches nothing until somebody who is not the repository says so
        """)
    }

    @Test(arguments: ["project", "directories", "trusted"])
    func `refuses a roles key the table does not have`(key: String) {
        // A misspelled `project = [...]` that loaded and did nothing would be a
        // user who believes they granted something and did not — which is the
        // one direction a trust list must never fail in.
        #expect(throws: Configuration.Invalid.unknownKey(table: "roles", key: key)) {
            try read("""
            [roles]
            \(key) = ["/Users/me/repos/one"]
            """)
        }
    }

    @Test(arguments: ["repos/one", "~/repos/one", "./one"])
    func `refuses a trusted project that is not an absolute path`(path: String) {
        // A relative entry names a different project depending on where the
        // server happened to be started, which is not a grant anybody can
        // reason about.
        #expect(throws: Configuration.Invalid.self) {
            try read("""
            [roles]
            projects = ["\(path)"]
            """)
        }
    }

    @Test func `separates a file it cannot read from a file that is wrong`() {
        // "Your configuration says something invalid" and "I could not open it"
        // need different fixes, so they are different answers.
        #expect(throws: Configuration.Invalid.unreadable(
            path: "/tmp/cowork-must-not-exist.toml")) {
            try Configuration.read(contentsOf: "/tmp/cowork-must-not-exist.toml")
        }
    }

    @Test func `carries every field of a real row through to the descriptor`() throws {
        // Reporting that nothing was dropped is not the same as proving what
        // was kept. This asserts the whole of one real row.
        let file = try Configuration.read(contentsOf: DescriptorTests.exampleConfigPath)

        // ADR 007 clause 10 added a field, so "the whole of one real row" is now
        // one field wider: the identity of the file the snapshot admitted. It is
        // stated the way a look states it, rather than as a literal, because a
        // device and inode differ on every machine — and because whether that
        // path exists at all is a property of the machine, not of the row.
        //
        // This asserts the WIRING — that resolution's observation reaches the
        // descriptor rather than being dropped between them. That the value is
        // the right one, and that dispatch refuses a file which changed under
        // it, is owned by `SpawnRefusesAReplacedExecutableTests`.
        let admitted = LaunchPreflight.of(NSHomeDirectory() + "/.grok/bin/grok").identity

        #expect(try #require(file.backends["grok"]) == Descriptor(
            executable: NSHomeDirectory() + "/.grok/bin/grok",
            executableIdentity: admitted,
            // `--trust` since 2026-09-05: grok reads a repo-local server only in
            // a folder it has been told to trust, and the servers file cowork
            // writes is repo-local.
            arguments: ["-p", "{task}", "--output-format", "json",
                        "--no-auto-update", "--always-approve", "--trust"],
            taskDelivery: .argv,
            environment: ["GROK_CLAUDE_MCPS_ENABLED": "false"],
            workspaceArguments: ["--cwd", "{workspace}"],
            standingFile: nil,
            isolation: nil,
            output: .jsonField,
            verdict: .stopReason,
            // The two `follow_up` is built out of, carried through for the first
            // time. This row reaches the descriptor whole, and "whole" now
            // includes where grok's handle is read from and how it goes back.
            continuationField: "sessionId",
            resumeArguments: ["-r", "{resume}"],
            // And, since 2026-09-05, how it is handed the tool servers a
            // dispatch names: a file in its own directory.
            mcpFile: ".grok/config.toml",
            mcpFileFormat: .mcpServersTOML))
    }

    @Test func `every key of the real file is either read or named as unbuilt`() throws {
        // The load-bearing claim of the whole milestone. Nothing is dropped:
        // a key is acted on, or it is in this list.
        let file = try Configuration.read(contentsOf: DescriptorTests.exampleConfigPath)

        // `continuation_field` and `resume_args` have LEFT this list, for both
        // rows that declare them. They are what `follow_up` is built out of, and
        // a key this build now acts on has no business still being named as
        // unbuilt — that would be the same lie in the other direction.
        #expect(file.unimplemented.sorted() == [
            .key(table: "cli.claude", named: "declare_args"),
            .key(table: "cli.claude", named: "session"),
            .parsedButNotPerformed(table: "cli.codex", named: "isolate"),
            .key(table: "cli.codex", named: "session"),
            .key(table: "cli.grok", named: "output_field"),
            .key(table: "cli.grok", named: "prepend_exe_dir_to_path"),
            .key(table: "cli.grok", named: "session"),
            .key(table: "cli.grok", named: "stop_reason_field"),
            .parsedButNotPerformed(table: "cli.grok", named: "verdict"),
            .parsedButNotPerformed(table: "cli.opencode", named: "isolate"),
            .parsedButNotPerformed(table: "cli.opencode", named: "standing_file"),
        ])
    }

    @Test func `a key read into the descriptor and performed by nobody is still reported`() throws {
        // Found while running the real journey, and the worst of the three
        // categories to leave unsaid: `isolate` and `standing_file` parse
        // perfectly, reach the descriptor, and are then acted on by nothing.
        // A user reading their own configuration would believe cowork was
        // isolating the worker and handing it standing prose.
        let file = try read("""
        [cli.x]
        executable = "/bin/x"
        args = ["{task}"]
        task_delivery = "argv"
        standing_file = "{workspace}/.cowork-standing.md"

          [cli.x.isolate]
          var = "XDG_CONFIG_HOME"
        """)

        #expect(file.unimplemented.sorted() == [
            .parsedButNotPerformed(table: "cli.x", named: "isolate"),
            .parsedButNotPerformed(table: "cli.x", named: "standing_file"),
        ])
        #expect(file.backends["x"]?.isolation?.variable == "XDG_CONFIG_HOME",
                "still parsed faithfully — what is missing is the doing, not the reading")
    }

    @Test func `reads the real providers, credentials still by reference`() throws {
        let file = try Configuration.read(contentsOf: DescriptorTests.exampleConfigPath)

        let local = try #require(file.providers["local"])
        #expect(local.baseURL == "http://127.0.0.1:8062")
        #expect(local.dialect == .openAICompatible)
        #expect(local.credential == nil, "a local server with no auth needs none")

        let anthropic = try #require(file.providers["anthropic"])
        #expect(anthropic.dialect == .anthropic)
        #expect(anthropic.chatPath == "v1/messages")
        #expect(anthropic.credential == CredentialReference(form: .environment,
                                                            name: "ANTHROPIC_API_KEY"))
    }

    @Test func `reads codex's seeded isolation with its tilde already expanded`() throws {
        let file = try Configuration.read(contentsOf: DescriptorTests.exampleConfigPath)
        let isolation = try #require(file.backends["codex"]?.isolation)

        #expect(isolation.variable == "CODEX_HOME")
        #expect(isolation.seed == NSHomeDirectory() + "/.codex/auth.json")
    }

    @Test func `reads grok's workspace arguments, which opencode declares none of`() throws {
        let file = try Configuration.read(contentsOf: DescriptorTests.exampleConfigPath)

        #expect(file.backends["grok"]?.workspaceArguments == ["--cwd", "{workspace}"])
        #expect(file.backends["opencode"]?.workspaceArguments == [],
                "spawned in its workspace already, so it needs no flag telling it where it is")
    }

    // MARK: A closed schema — ADR 005 clause 3

    @Test(arguments: ["PATH", "HOME", "USER", "LANG",
                      "COWORK_DISPATCH_ID", "COWORK_ROOT",
                      "DYLD_INSERT_LIBRARIES", "DYLD_LIBRARY_PATH", "LD_PRELOAD"])
    func `refuses an execution-sensitive key in a backend's environment`(key: String) {
        // ADR 006 clause 6. These decide what runs, who it runs as, and what
        // gets loaded into it before any of the program's own code — so cowork
        // supplies its reviewed baseline and a row may not replace it. Refused
        // at load, where the person who wrote the line is the one who sees it.
        #expect(throws: Configuration.Invalid.protectedEnvironmentKey(table: "cli.x.env",
                                                                      key: key)) {
            try read("""
            [cli.x]
            executable = "/bin/x"
            args = ["{task}"]
            task_delivery = "argv"

              [cli.x.env]
              \(key) = "whatever the row wanted"
            """)
        }
    }

    @Test func `a backend may still declare an ordinary environment entry`() throws {
        // The refusal above is narrow on purpose: a row naming its model, or
        // switching off an agent's auto-update, is the whole reason the key
        // exists.
        let file = try read("""
        [cli.x]
        executable = "/bin/x"
        args = ["{task}"]
        task_delivery = "argv"

          [cli.x.env]
          OPENCODE_MODEL = "omlx/Ornith-1.0-9B-4bit"
          PATH_TO_SOMETHING = "/not/actually/PATH"
        """)

        #expect(file.backends["x"]?.environment == [
            "OPENCODE_MODEL": "omlx/Ornith-1.0-9B-4bit",
            "PATH_TO_SOMETHING": "/not/actually/PATH",
        ], "a key that merely starts with a protected one's name is not that key")
    }

    @Test func `refuses a literal secret where a credential reference belongs`() {
        // ADR 006 clause 1 reaching the file at last: this is the refusal that
        // makes a configuration safe to commit.
        #expect(throws: Configuration.Invalid.credentialNotAReference(table: "provider.x")) {
            try read("""
            [provider.x]
            base_url = "https://api.example.com"
            kind = "openai_compatible"
            credential = "sk-ant-api03-realsecretvalue"
            """)
        }
    }

    // `timeout_seconds` is here deliberately rather than by coincidence. It is a
    // real `[cli.<name>]` key, so it is the misspelling a user is most likely to
    // make — and the endpoint design turned down a per-provider deadline BY
    // NAME, on the grounds that this closed table already refuses one. That
    // argument is only sound while the refusal actually happens.
    @Test(arguments: ["base_ur1", "url", "api_key", "models", "timeout_seconds"])
    func `refuses an unknown key on a provider`(key: String) {
        #expect(throws: Configuration.Invalid.unknownKey(table: "provider.x", key: key)) {
            try read("""
            [provider.x]
            base_url = "https://api.example.com"
            kind = "openai_compatible"
            \(key) = "whatever"
            """)
        }
    }

    @Test func `refuses a provider dialect it does not recognise`() {
        #expect(throws: Configuration.Invalid.unknownDialect(table: "provider.x",
                                                                 named: "openai")) {
            try read("""
            [provider.x]
            base_url = "https://api.example.com"
            kind = "openai"
            """)
        }
    }

    @Test func `refuses a verdict rule that is not a reviewed one`() {
        // ADR 001 clause 4 at the file boundary: configuration selects a tested
        // rule and may never author one, because configuration that can define
        // failure as success is configuration that can lie.
        #expect(throws: Configuration.Invalid.unknownVerdictRule(table: "cli.x",
                                                                    named: "always_succeed")) {
            try read("""
            [cli.x]
            executable = "/bin/x"
            args = ["{task}"]
            task_delivery = "argv"
            verdict = "always_succeed"
            """)
        }
    }

    @Test func `refuses a value of the wrong shape rather than coercing it`() {
        #expect(throws: Configuration.Invalid.wrongType(table: "cli.x", key: "args",
                                                            wanted: "a list of strings")) {
            try read("""
            [cli.x]
            executable = "/bin/x"
            args = "{task}"
            task_delivery = "argv"
            """)
        }
    }

    // MARK: Profiles come from the file too

    @Test func `reads a profile's three kinds of member`() throws {
        let file = try read("""
        [profile.local]
        cli = ["opencode", "codex"]
        providers = ["omlx"]
        models = ["anthropic/claude-opus-5"]
        """)

        #expect(file.profiles == [Profile(name: "local", members: [
            .cli("opencode"), .cli("codex"), .provider("omlx"),
            .model(provider: "anthropic", model: "claude-opus-5"),
        ])])
    }

    @Test(arguments: ["anthropic", "/claude-opus-5", "anthropic/", "", "a/b/c"])
    func `refuses a model selector that is not provider slash model`(selector: String) {
        #expect(throws: Configuration.Invalid.wrongType(table: "profile.p", key: "models",
                                                            wanted: "provider/model selectors")) {
            try read("""
            [profile.p]
            models = ["\(selector)"]
            """)
        }
    }

    // MARK: The project's own file — absent is not empty

    @Test func `a project naming no profiles is not a project naming none`() throws {
        // ADR 005 clause 9, carried all the way from the bytes. The two cases
        // must stay two cases at every layer, because collapsing them anywhere
        // is what turns "expose nothing" into "expose everything".
        #expect(try Configuration.selection(in: try CoworkTOML.read("")) == .absent)
        #expect(try Configuration.selection(in: try CoworkTOML.read("profiles = []"))
            == .selecting([]))
        #expect(try Configuration.selection(in: try CoworkTOML.read(#"profiles = ["local"]"#))
            == .selecting(["local"]))
    }

    @Test(arguments: [#"profiles = "local""#, "profiles = true", "profiles = [1]"])
    func `refuses a profiles key that is not a list of strings`(line: String) {
        // A credential boundary in disguise: if an unusable value were mistaken
        // for silence, every globally authorised backend would become visible.
        #expect(throws: Configuration.Invalid.wrongType(table: "", key: "profiles",
                                                            wanted: "a list of strings")) {
            try Configuration.selection(in: try CoworkTOML.read(line))
        }
    }
}
//: @use-case:end dispatch.configuration.nothing_in_the_file_is_quietly_passed_over
