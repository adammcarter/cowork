@testable import CoworkKit
import Foundation
import Testing

/// COWORK NAMES CALLS, AND EVERY ONE OF THEM HAS TO RESOLVE.
///
/// A `next:` directive is not prose. It is a ready-to-send call, minted by
/// `DispatchStatus` and by the monitor's terminal block, and a caller obeys it
/// without reading it. So a tool renamed in the transport and not here does not
/// produce a tool an agent cannot find — it produces a tool COWORK ITSELF told
/// the agent to call, which is the same defect one turn worse: the caller did
/// everything right and still has nowhere to go.
///
/// That is why the names live in `CoworkTool`, in this module, rather than in
/// `main.swift` where they are served. This suite is the check that nothing has
/// gone back to spelling one by hand.
@Suite
struct EveryCallCoworkNamesIsAToolItServesTests {
    private let id = DispatchID(value: "d_TOOL-NAMES-RESOLVE")

    /// The thirteen, written out rather than read from `CoworkTool`, for the
    /// reason `TheDirectiveIsAPureFunctionOfTheStateTests` writes its state
    /// table out: a suite that asks the subject what it holds and then checks
    /// the subject against its own answer passes for any list at all.
    private static let served: Set<String> = [
        "dispatch_start", "dispatch_resume", "dispatch_reply", "dispatch_finish",
        "dispatch_cancel", "dispatch_status", "dispatch_wait", "dispatch_output",
        "dispatch_list", "dispatch_tags",
        "backend_list", "backend_models", "backend_prove",
    ]

    @Test func `the registry holds exactly the thirteen served names`() {
        #expect(CoworkTool.served == Self.served, """
        Held and not named: \(CoworkTool.served.subtracting(Self.served).sorted()). \
        Named and not held: \(Self.served.subtracting(CoworkTool.served).sorted()).
        """)
        #expect(CoworkTool.allCases.count == 13)
    }

    /// A retired name resolves to a served one, and is not itself served.
    ///
    /// The second half is what stops a rename map becoming an alias table by
    /// accident: a key that is also a served name would be a spelling this build
    /// both answers and forwards.
    @Test func `every retired name forwards to a served tool and is not one`() {
        for (old, now) in CoworkTool.renamed {
            #expect(Self.served.contains(now.rawValue),
                    "`\(old)` forwards to `\(now.rawValue)`, which nothing serves")
            #expect(!Self.served.contains(old),
                    "`\(old)` is both served and forwarded, which is an alias")
            let message = try? #require(CoworkTool.renaming(old))
            #expect(message?.contains(now.rawValue) == true,
                    "the refusal for `\(old)` does not name `\(now.rawValue)`: \(message ?? "")")
        }
        #expect(CoworkTool.renaming("telepathy") == nil,
                "cowork invents no replacement for a name it never served")
    }

    // MARK: The directives themselves

    /// The live arm: every state where a worker may still move names a call, and
    /// the call is one this build serves.
    @Test(arguments: DispatchState.allCases)
    func `the directive a state produces names a served tool`(_ state: DispatchState) throws {
        let rendered = status(state).rendered
        guard let directive = Self.directive(in: rendered) else { return }

        #expect(Self.served.contains(directive), """
        \(state.rawValue) directs a caller to `\(directive)`, which is not a tool this build \
        serves. A caller obeys a directive without reading it: \(rendered)
        """)
    }

    /// The ending arm, where the transcript is short of what the worker said.
    /// The fixture sets the incompleteness itself, which would be circular if
    /// this suite were claiming WHEN the directive appears — it is not. It
    /// claims only that whatever name that arm mints is a name that resolves.
    @Test func `an ending with bytes left to fetch names a served tool`() throws {
        let clipped = RetainedOutput(
            standardOutput: Transcript(text: "the first part", droppedBytes: 4096))
        let rendered = status(.succeeded, output: clipped).rendered
        let directive = try #require(Self.directive(in: rendered), """
        an ending holding a clipped transcript names the call that reads the rest: \(rendered)
        """)

        #expect(Self.served.contains(directive),
                "`\(directive)` is not a tool this build serves: \(rendered)")
    }

    /// And the OTHER call cowork writes into a status — the one that fetches the
    /// exact task, on its own `task-info:` line rather than on line one.
    @Test func `the task-info call names a served tool`() throws {
        let rendered = status(.running).rendered
        let line = try #require(
            rendered.split(separator: "\n").first { $0.hasPrefix("task-info: ") },
            "a bounded task head carries the call that fetches the rest: \(rendered)")

        let named = try #require(Self.toolNamed(in: String(line.dropFirst("task-info: ".count))))
        #expect(Self.served.contains(named),
                "`\(named)` is not a tool this build serves: \(line)")
    }

    // MARK: Fixtures

    private func status(_ state: DispatchState,
                       output: RetainedOutput? = nil) -> DispatchStatus {
        DispatchStatus(id: id, backend: "helper",
                       // Long enough that the head is bounded and the
                       // `task-info:` call is written.
                       task: String(repeating: "work ", count: 400),
                       workspace: nil,
                       state: state, verdict: nil, containment: .pending,
                       outputSettlement: .complete, output: output, session: nil,
                       standing: nil, continuation: nil)
    }

    /// The tool named by the `next:` line, or nil when the state names no call.
    private static func directive(in text: String) -> String? {
        guard let first = text.split(separator: "\n", omittingEmptySubsequences: false).first,
              first.hasPrefix("next: ") else { return nil }
        return toolNamed(in: String(first.dropFirst("next: ".count)))
    }

    /// `{"tool":"x",…}` — read as text, because this target has no business
    /// owning a second JSON reader.
    private static func toolNamed(in call: String) -> String? {
        let opening = #""tool":""#
        guard let start = call.range(of: opening) else { return nil }
        let rest = call[start.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[rest.startIndex..<end])
    }
}
