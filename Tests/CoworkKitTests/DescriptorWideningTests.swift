@testable import CoworkKit
import Foundation
import Testing

/// The rest of the CLI descriptor: the keys `examples/config.toml` uses that
/// S1 deliberately did not read.
///
/// Additive by design — everything S1 built keeps working untouched, which is
/// the whole reason S1 borrowed the file's real key names instead of inventing
/// private ones.
@Suite
struct DescriptorWideningTests {
    private let granted = ResolvedWorkspace(path: "/canonical/granted",
                                            identity: FileIdentity(device: 1, inode: 2))

    // MARK: workspace_args — telling a worker where it is

    @Test func `substitutes the workspace into the arguments that declare it`() {
        // grok's real row: it insists on being told rather than reading cwd.
        let descriptor = Descriptor(executable: "/bin/grok", arguments: ["run", "{task}"],
                                    taskDelivery: .argv,
                                    workspaceArguments: ["--cwd", "{workspace}"])

        let invocation = Invocation.building("work", with: descriptor, in: granted)

        #expect(invocation.arguments == ["run", "work", "--cwd", "/canonical/granted"],
                "the workspace arguments follow the row's own, not the other way round")
    }

    @Test func `adds no workspace arguments when the dispatch is unconfined`() {
        let descriptor = Descriptor(executable: "/bin/grok", arguments: ["run", "{task}"],
                                    taskDelivery: .argv,
                                    workspaceArguments: ["--cwd", "{workspace}"])

        let invocation = Invocation.building("work", with: descriptor, in: nil)

        #expect(invocation.arguments == ["run", "work"],
                "there is no workspace to name, and a flag with nothing after it is worse than none")
    }

    @Test func `adds no workspace arguments when the backend declares none`() {
        // opencode's real row: spawned in the workspace already, so it needs no
        // flag telling it where it is.
        let descriptor = Descriptor(executable: "/bin/opencode", arguments: ["run", "{task}"],
                                    taskDelivery: .argv)

        let invocation = Invocation.building("work", with: descriptor, in: granted)

        #expect(invocation.arguments == ["run", "work"])
    }

    @Test(arguments: ["/path with spaces/here", "/path'with\"quotes", "/tmp/x"])
    func `substitutes the workspace whole, like the task`(path: String) {
        let descriptor = Descriptor(executable: "/bin/grok", arguments: ["run"],
                                    taskDelivery: .stdinRaw,
                                    workspaceArguments: ["-C", "{workspace}"])
        let workspace = ResolvedWorkspace(path: path,
                                          identity: FileIdentity(device: 1, inode: 2))

        let invocation = Invocation.building("work", with: descriptor, in: workspace)

        // As the KERNEL spells it since 2026-09-05 — `/private/tmp/x` for a
        // `/tmp/x` that exists — because that is the directory the worker is
        // standing in, and grok took the two spellings for two projects. A
        // path the kernel cannot resolve is passed through exactly as given.
        #expect(invocation.arguments == ["run", "-C", workspace.canonicalPath],
                "one element in, one element out — a path is data exactly as a task is")
        #expect(invocation.arguments.count == 3)
    }

    @Test(arguments: ["prefix{workspace}", "{workspace}suffix", "a {workspace} b", "{WORKSPACE}"])
    func `leaves a workspace argument that merely contains the token untouched`(argument: String) {
        // The same rule as the task token, and worth its own test: without it,
        // a substring replacement would pass every other test here.
        let descriptor = Descriptor(executable: "/bin/grok", arguments: ["run"],
                                    taskDelivery: .stdinRaw,
                                    workspaceArguments: [argument])

        let invocation = Invocation.building("work", with: descriptor, in: granted)

        #expect(invocation.arguments == ["run", argument])
    }

    // MARK: standing_file — prose that outlives a turn

    @Test func `substitutes the workspace into the standing file's own path`() {
        let descriptor = Descriptor(executable: "/bin/opencode", arguments: ["{task}"],
                                    taskDelivery: .argv,
                                    standingFile: "{workspace}/.cowork-standing.md")

        let invocation = Invocation.building("work", with: descriptor, in: granted)

        #expect(invocation.standingFile == "/canonical/granted/.cowork-standing.md")
    }

    @Test func `has no standing file when the backend declares none`() {
        let descriptor = Descriptor(executable: "/bin/cat", arguments: ["{task}"],
                                    taskDelivery: .argv)

        #expect(Invocation.building("work", with: descriptor, in: granted).standingFile == nil)
    }

    // MARK: isolate — a config directory the worker cannot escape

    @Test func `names the variable the isolation directory is handed through`() {
        let descriptor = Descriptor(executable: "/bin/opencode", arguments: ["{task}"],
                                    taskDelivery: .argv,
                                    isolation: Descriptor.Isolation(variable: "XDG_CONFIG_HOME"))

        #expect(descriptor.isolation?.variable == "XDG_CONFIG_HOME")
    }

    @Test func `carries the seed when one is declared, and none when it is not`() {
        let seeded = Descriptor.Isolation(variable: "CODEX_HOME", seed: "~/.codex/auth.json")
        let empty = Descriptor.Isolation(variable: "XDG_CONFIG_HOME")

        #expect(seeded.seed == "~/.codex/auth.json")
        #expect(empty.seed == nil,
                "no seed means a fresh empty directory — the opposite intent, and worth telling apart")
    }

    @Test func `an empty seed is not the same as no seed`() {
        // Declared-but-blank is a broken row, not a request for an empty
        // directory. Collapsing the two would silently turn a
        // misconfiguration into the opposite of what was asked for.
        let blank = Descriptor.Isolation(variable: "XDG_CONFIG_HOME", seed: "")
        let none = Descriptor.Isolation(variable: "XDG_CONFIG_HOME")

        #expect(blank != none)
        #expect(blank.seed == "")
    }

    // MARK: output and verdict — what config may choose

    @Test(arguments: [
        ("raw", Descriptor.Output.raw),
        ("json_field", Descriptor.Output.jsonField),
        ("stream_json_result", Descriptor.Output.streamJSONResult),
    ])
    func `reads the declared output extractor`(named: String, expected: Descriptor.Output) {
        #expect(Descriptor.Output(configValue: named) == expected)
    }

    @Test(arguments: [
        ("exit_code", Descriptor.VerdictRule.exitCode),
        ("declared_result", Descriptor.VerdictRule.declaredResult),
        ("stop_reason", Descriptor.VerdictRule.stopReason),
    ])
    func `reads the declared verdict rule`(named: String, expected: Descriptor.VerdictRule) {
        #expect(Descriptor.VerdictRule(configValue: named) == expected)
    }

    @Test(arguments: ["", "always_succeed", "exitcode", "EXIT_CODE", "text == 'ok'"])
    func `refuses a verdict rule that is not a reviewed one`(named: String) {
        // ADR 007 clause 5 and ADR 001 clause 4: config selects a named, closed
        // strategy. It may never author one, because configuration that can
        // define failure as success is configuration that can lie.
        #expect(Descriptor.VerdictRule(configValue: named) == nil)
    }

    @Test(arguments: ["", "text", "RAW", "json", "regex:.*"])
    func `refuses an output extractor that is not a reviewed one`(named: String) {
        #expect(Descriptor.Output(configValue: named) == nil)
    }

    // MARK: What widening must not break

    @Test func `a descriptor declaring none of these still builds its invocation`() {
        // S1's descriptor, untouched. Widening adds fields; it does not move
        // anything already built on.
        let descriptor = Descriptor(executable: "~/.opencode/bin/opencode",
                                    arguments: ["run", "{task}"], taskDelivery: .argv)

        let invocation = Invocation.building("do the thing", with: descriptor)

        #expect(invocation.executable == "~/.opencode/bin/opencode")
        #expect(invocation.arguments == ["run", "do the thing"])
        #expect(invocation.stdin == nil)
        #expect(invocation.standingFile == nil)
    }

    @Test func `a descriptor declaring no output or verdict gets the weakest honest defaults`() {
        // The defaults matter: they are what every row that says nothing gets.
        // `raw` claims no structure it has not seen, and `exit_code` is the
        // weakest verdict there is — both err towards claiming less.
        let descriptor = Descriptor(executable: "/bin/cat", arguments: ["{task}"],
                                    taskDelivery: .argv)

        #expect(descriptor.output == .raw)
        #expect(descriptor.verdict == .exitCode)
    }
}
