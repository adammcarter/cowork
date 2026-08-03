import CoworkKit
import Foundation
import Testing

/// What a descriptor makes of a task: the argv, the stdin, and the environment
/// a worker is launched with. ADR 007 clauses 2 and 3, and the legacy
/// `ConfiguredDriver` whose substitution rule is copied exactly — an argument
/// that *is* `{task}` is replaced; one that merely contains it is inert, and
/// nothing is ever parsed as command text.
///
/// This scope reads four config keys — `executable`, `args`, `task_delivery`,
/// `[env]` — because that is all the opencode journey needs. Reading the whole
/// file faithfully is S10–S13.
@Suite
struct InvocationTests {

    /// opencode's real row, as `examples/config.toml` declares it.
    private let opencode = Descriptor(
        executable: "~/.opencode/bin/opencode",
        arguments: ["run", "{task}"],
        taskDelivery: .argv)

    // MARK: What is actually run

    @Test func `carries the executable the descriptor named`() {
        let invocation = Invocation.building("work", with: opencode)

        #expect(invocation.executable == "~/.opencode/bin/opencode",
                "an invocation nobody can launch is not an invocation")
    }

    // MARK: Substitution is whole-argument, or it is nothing

    @Test func `replaces an argument that is exactly the task token`() {
        let invocation = Invocation.building("do the thing", with: opencode)

        #expect(invocation.arguments == ["run", "do the thing"])
    }

    @Test(arguments: [
        "prefix{task}", "{task}suffix", "{task}{task}", "a {task} b", "{{task}}", "{TASK}",
    ])
    func `leaves an argument that merely contains the token untouched`(argument: String) {
        let descriptor = Descriptor(executable: "/bin/echo", arguments: [argument],
                                    taskDelivery: .argv)

        let invocation = Invocation.building("the task", with: descriptor)

        #expect(invocation.arguments == [argument],
                "only an argument that IS the token is replaced — a value containing it is inert")
    }

    @Test func `replaces every occurrence when the token appears more than once`() {
        let descriptor = Descriptor(executable: "/bin/echo",
                                    arguments: ["{task}", "--then", "{task}"],
                                    taskDelivery: .argv)

        let invocation = Invocation.building("twice", with: descriptor)

        #expect(invocation.arguments == ["twice", "--then", "twice"])
    }

    @Test(arguments: [
        "--force", "-rf /tmp/cowork-must-not-exist", "; touch /tmp/cowork-must-not-exist",
        "$(touch /tmp/cowork-must-not-exist)", "one two three", "a'b\"c", "", "  ",
        "line\nbreak", "unicode ✂ ok",
    ])
    func `keeps the task whole however it is shaped`(task: String) {
        let invocation = Invocation.building(task, with: opencode)

        #expect(invocation.arguments == ["run", task],
                "one element in, one element out — nothing splits, quotes or escapes it")
        #expect(!FileManager.default.fileExists(atPath: "/tmp/cowork-must-not-exist"))
    }

    @Test func `passes arguments through unchanged when none is a token`() {
        let descriptor = Descriptor(executable: "/bin/echo", arguments: ["exec", "--quiet"],
                                    taskDelivery: .stdinRaw)

        let invocation = Invocation.building("the task", with: descriptor)

        #expect(invocation.arguments == ["exec", "--quiet"])
    }

    // MARK: Where the task is carried

    @Test func `argv delivery puts the task in the arguments and nothing on stdin`() {
        let invocation = Invocation.building("do the thing", with: opencode)

        #expect(invocation.arguments == ["run", "do the thing"])
        #expect(invocation.stdin == nil)
    }

    @Test func `stdin delivery puts the task on stdin and leaves the arguments alone`() {
        let descriptor = Descriptor(executable: "/bin/cat", arguments: ["exec"],
                                    taskDelivery: .stdinRaw)

        let invocation = Invocation.building("read me", with: descriptor)

        #expect(invocation.arguments == ["exec"])
        #expect(invocation.stdin == Data("read me".utf8))
    }

    @Test func `stdin delivery leaves a task token in the arguments unsubstituted`() {
        let descriptor = Descriptor(executable: "/bin/cat", arguments: ["exec", "{task}"],
                                    taskDelivery: .stdinRaw)

        let invocation = Invocation.building("read me", with: descriptor)

        #expect(invocation.arguments == ["exec", "{task}"],
                "the task went to stdin; substituting it into argv as well would deliver it twice")
        #expect(invocation.stdin == Data("read me".utf8))
    }

    // MARK: The environment

    @Test func `carries the descriptor's environment entries`() {
        let descriptor = Descriptor(executable: "/bin/echo", arguments: ["{task}"],
                                    taskDelivery: .argv,
                                    environment: ["OPENCODE_MODEL": "omlx/Ornith-1.0-9B-4bit"])

        let invocation = Invocation.building("work", with: descriptor)

        #expect(invocation.environment == ["OPENCODE_MODEL": "omlx/Ornith-1.0-9B-4bit"])
    }

    @Test func `an entry overrides the base rather than duplicating it`() {
        let descriptor = Descriptor(executable: "/bin/echo", arguments: ["{task}"],
                                    taskDelivery: .argv,
                                    environment: ["PATH": "/backend/bin"])

        let invocation = Invocation.building("work", with: descriptor)
            .overriding(["PATH": "/base/bin", "HOME": "/home/someone"])

        #expect(invocation.environment == ["PATH": "/backend/bin", "HOME": "/home/someone"],
                "the backend's own entry wins — that is how a row puts its bin dir first")
    }

    @Test func `builds no environment when the descriptor declares none`() {
        let invocation = Invocation.building("work", with: opencode)

        #expect(invocation.environment.isEmpty)
    }
}

/// Reading a descriptor out of the real cowork TOML.
///
/// **These belong to S10–S13, the config-file milestone, not to S1.** S1 gives
/// `Descriptor` the file's own key names so that milestone widens the format by
/// adding fields rather than reshaping everything built on top; actually
/// reading TOML is its own work with its own decision behind it (see
/// `decisions-to-audit.md`). Named here so the gap is loud rather than absent.
@Suite
struct DescriptorTests {

    @Test func `reads the executable, arguments and delivery of a backend`() { unimplemented() }

    @Test func `expands a leading tilde in the executable path`() { unimplemented() }

    @Test func `reads the environment table when a backend declares one`() { unimplemented() }

    @Test func `refuses a delivery it does not recognise`() { unimplemented() }

    @Test func `refuses a backend with no executable`() { unimplemented() }

    @Test func `refuses argv delivery when no argument is the task token`() { unimplemented() }

    @Test func `ignores a key this version does not implement rather than misreading it`() { unimplemented() }

    @Test func `builds the invocation opencode needs from the real example config`() { unimplemented() }
}
