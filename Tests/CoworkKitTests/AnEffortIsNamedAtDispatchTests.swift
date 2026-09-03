import Foundation
import Testing

@testable import CoworkKit

/// How hard a worker thinks is a CHOICE, not a property of a row.
///
/// Six codex rows in the owner's configuration differed in two values — the
/// model and the reasoning effort — and repeated twenty arguments apiece to say
/// so, the same five MCP server declarations copied into each. The model was
/// already nameable at dispatch. The effort was not, so every combination
/// needed its own row, and the file said as much in a comment claiming effort
/// "CANNOT BE PARAMETERISED".
///
/// It is the model's twin in every respect that matters: substring
/// substitution, refused at load when the array names no token, refused at
/// dispatch when a row declares none, inherited by a resume.
@Suite
struct AnEffortIsNamedAtDispatchTests {

    private func row(_ effortArguments: [String]) -> Descriptor {
        Descriptor(executable: "/bin/echo", arguments: ["run"],
                   taskDelivery: .stdinRaw, effortArguments: effortArguments)
    }

    @Test func `the value lands where the row said it goes`() {
        let built = Invocation.building(
            "work", with: row(["-c", "model_reasoning_effort={effort}"]), effort: "xhigh")

        #expect(built.arguments == ["run", "-c", "model_reasoning_effort=xhigh"],
                """
                substring, not whole-element: the value arrives as part of a \
                larger argument, which is the shape this is for. \(built.arguments)
                """)
    }

    @Test func `a row that takes no effort is launched exactly as declared`() {
        let built = Invocation.building("work", with: row([]), effort: "xhigh")

        #expect(built.arguments == ["run"],
                """
                nothing is invented and nothing is appended. The refusal for \
                this case lives at dispatch, where the caller can be told; \
                here the array is simply what the row declared. \(built.arguments)
                """)
    }

    @Test func `no effort named leaves the flag off entirely`() {
        let built = Invocation.building("work", with: row(["-c", "effort={effort}"]))

        #expect(built.arguments == ["run"],
                "a flag with nothing after it is worse than no flag at all. \(built.arguments)")
    }

    /// The model chooses the worker; the effort qualifies a run whose worker is
    /// already chosen. Ordering is observable to a real agent, so it is decided
    /// rather than left to whoever wrote the launch.
    @Test func `the model is named before the effort`() {
        let both = Descriptor(executable: "/bin/echo", arguments: ["run"],
                              taskDelivery: .stdinRaw,
                              modelArguments: ["-m", "{model}"],
                              effortArguments: ["-c", "effort={effort}"])
        let built = Invocation.building("work", with: both, model: "a-model", effort: "high")

        #expect(built.arguments == ["run", "-m", "a-model", "-c", "effort=high"], "\(built.arguments)")
    }

    /// **The safety property.** A value becomes exactly one argv element and can
    /// never introduce another, whatever is in it. It is not shell-interpreted,
    /// and it is rendered from the DECLARED argument rather than from anything
    /// already rendered, so it can never become a second token.
    @Test(arguments: [
        "with spaces in it",
        "--not-a-flag",
        "quote\"inside",
        "semi; rm -rf /",
        "line\nbreak",
        "{model}",
        "{task}",
    ])
    func `a hostile effort is one argument and nothing more`(_ hostile: String) {
        let built = Invocation.building(
            "work", with: row(["-c", "effort={effort}"]), effort: hostile)

        #expect(built.arguments.count == 3,
                "one declared argument, one argv element, always. \(built.arguments)")
        #expect(built.arguments[2] == "effort=\(hostile)",
                "carried literally, never re-scanned. \(built.arguments)")
    }

    @Test func `an effort naming another token reaches the worker as those bytes`() {
        let both = Descriptor(executable: "/bin/echo", arguments: ["run"],
                              taskDelivery: .stdinRaw,
                              modelArguments: ["-m", "{model}"],
                              effortArguments: ["-c", "effort={effort}"])
        let built = Invocation.building("work", with: both, model: "{effort}", effort: "{model}")

        #expect(built.arguments == ["run", "-m", "{effort}", "-c", "effort={model}"],
                """
                neither value is re-scanned, so one cannot expand into the \
                other. \(built.arguments)
                """)
    }
}
