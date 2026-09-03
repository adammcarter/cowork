import Foundation
import Testing

/// ADR 016 clause 4 at EVERY boundary: a tool refuses an argument it does not
/// declare, BY NAME, rather than reading the keys it knows and passing silently
/// over the rest.
///
/// ```
///   caller ──► tool ──┬── a key it declares      read
///                     └── a key it does not      REFUSED, and the key is named
/// ```
///
/// The rule was hand-written fourteen times, and two of the fourteen advertised
/// `additionalProperties: false` while enforcing nothing. Fourteen copies is why
/// two were missing, and four of the fourteen had a test. This suite is the
/// other nine.
///
/// **Every stray key here is a key some OTHER tool declares.** That is the whole
/// design of the table: a vocabulary attached anywhere below the tool — to a
/// renderer, a decoder, a helper two calls down — inherits the union of
/// everything its callers accept, and a test using an invented word like
/// `scapegoat` would be green against exactly that mistake. `status` and
/// `cancel` are handed `timeout_seconds` for that reason: all three of
/// `status`, `cancel` and `wait` render through one function, and `wait`
/// legitimately reads a limit.
@Suite
struct EveryToolRefusesAKeyItDoesNotDeclare {

    /// One well-formed call per core tool, with one stray key added.
    ///
    /// The arguments a tool REQUIRES are all present and valid, so the refusal
    /// is provably about the stray key: a build that had simply forgotten the
    /// check would still refuse a call missing a required argument, and every
    /// arm here would be green against the wrong contract.
    enum Call: String, CaseIterable, Sendable {
        // The case names are the jobs; the raw values are the served names, and
        // they are two different things since the tools were grouped into the
        // `dispatch_*` and `backend_*` families.
        case dispatch = "dispatch_start"
        case status = "dispatch_status"
        case cancel = "dispatch_cancel"
        case list = "dispatch_list"
        case tags = "dispatch_tags"
        case capabilities = "backend_list"
        case catalogue = "backend_models"
        case hands = "backend_prove"
        case wait = "dispatch_wait"
        case reply = "dispatch_reply"
        case finish = "dispatch_finish"
        case output = "dispatch_output"
        case resume = "dispatch_resume"

        var tool: String { rawValue }

        /// A key this tool does not declare — and, except for `force`, one that
        /// another tool does.
        var stray: String {
            switch self {
            case .dispatch: "timeout_seconds"   // wait's
            case .status: "timeout_seconds"     // wait's, through the shared renderer
            case .cancel: "timeout_seconds"     // wait's, through the shared renderer
            case .list: "max_bytes"             // output's
            case .tags: "task"                  // list's
            case .capabilities: "workspace"     // dispatch's
            case .catalogue: "id"               // every identifier tool's
            case .hands: "id"                   // every identifier tool's
            case .wait: "scope"                 // list's
            case .reply: "standing"             // dispatch's
            case .finish: "message"             // reply's
            case .output: "state"               // list's
            case .resume: "workspace"           // dispatch's, and NEVER resume's:
                                                // a resume inherits its
                                                // predecessor's directory
            }
        }

        /// Valid required arguments, and nothing else. The identifiers name no
        /// real dispatch on purpose: the declared-keys gate is ahead of the
        /// record lookup, so a refusal that named the missing dispatch instead
        /// would be this suite catching the check in the wrong order.
        var arguments: [String: Any] {
            switch self {
            case .dispatch:
                ["task": "work", "backend": "yes", "workspace": NSNull()]
            case .status, .cancel, .wait:
                ["id": "d_nobody"]
            case .list, .tags:
                ["scope": "global"]
            case .capabilities, .catalogue:
                [:]
            case .hands:
                ["backend": "yes"]
            case .reply:
                ["id": "d_nobody", "expected_turn_id": 1, "message": "hello"]
            case .finish:
                ["id": "d_nobody", "expected_turn_id": 1]
            case .output:
                ["id": "d_nobody", "source": "stdout"]
            case .resume:
                ["id": "d_nobody", "task": "more"]
            }
        }
    }

    @Test(arguments: Call.allCases)
    func `a core tool refuses a key it does not declare, and names it`(call: Call) throws {
        #expect(canaryIsAbsent)
        var arguments = call.arguments
        arguments[call.stray] = "1"

        let replies = try ask([.initialize, .initialized,
                               .call(id: 2, call.tool, arguments)],
                              environment: try sandbox())

        let refused = try #require(replies[2])
        #expect(refused.isError,
                "`\(call.stray)` was accepted by `\(call.tool)` and quietly ignored: \(refused.text)")
        #expect(refused.text.hasPrefix("refused: "),
                "an undeclared key is a refusal, never a fault: \(refused.text)")
        #expect(refused.text.contains("`\(call.stray)` is not an argument it declares"),
                "the refusal must name the key that was not declared: \(refused.text)")
        #expect(refused.text.contains(call.tool),
                "and name the tool whose vocabulary it is: \(refused.text)")
    }

    /// A role tool's slots are closed too, and this is the arm that says so
    /// about the key the design exists to refuse: there is no catch-all.
    @Test func `a role tool refuses a key it does not declare, and names it`() throws {
        #expect(canaryIsAbsent)
        let stage = try JourneyStage()
        let directory = URL(fileURLWithPath: stage.path("roles"))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Self.review.write(to: directory.appendingPathComponent("review.role"),
                              atomically: true, encoding: .utf8)
        let environment = try stage.configured(
            stage.backend("worker", running: try stage.script("worker", "exit 0")))

        let replies = try ask([
            .initialize, .initialized,
            .call(id: 2, "role_review",
                  ["intent": "a journey dispatch", "brief": "look at it", "backend": "worker", "workspace": NSNull(),
                   "extra_instructions": "and also do this"]),
        ], environment: environment)

        let refused = try #require(replies[2])
        #expect(refused.isError,
                "a catch-all was accepted and folded into somebody's template: \(refused.text)")
        #expect(refused.text.contains("`extra_instructions` is not an argument it declares"),
                "the refusal must name the key: \(refused.text)")
        #expect(refused.text.contains("role_review"),
                "and the role tool it was sent to: \(refused.text)")
        #expect(refused.text.contains("there is no extra-instructions field"),
                "a role's slots are closed, and the refusal says so: \(refused.text)")
    }

    private static let review = """
    name = "review"
    description = "Review a target against a shared brief."

    [[slot]]
    name = "brief"
    description = "The shared brief every reviewer gets."
    ---
    You are reviewing.

    Brief:
    {brief}
    """

    /// A configuration and a records directory of this suite's own, so nothing
    /// here can read — or write to — the user's real ones.
    private func sandbox() throws -> [String: String] {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cowork-closed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let configuration = directory.appendingPathComponent("config.toml")
        try """
        [cli.yes]
        executable = "/bin/sh"
        args = ["-c", "exit 0", "{task}"]
        task_delivery = "argv"
        """.write(to: configuration, atomically: true, encoding: .utf8)
        return ["COWORK_CONFIG": configuration.path,
                "COWORK_RECORDS": directory.appendingPathComponent("dispatches").path]
    }
}
