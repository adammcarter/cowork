//: @use-case:dispatch.start.an_absent_workspace_is_recorded_as_unconfined
import Foundation
import Testing

/// The journey for `dispatch.start.an_absent_workspace_is_recorded_as_unconfined`.
///
/// Two decisions, and the row's own identifier still carries the word that was
/// wrong. `unconfined` describes the worker's AUTHORITY — that it is loose on
/// the machine by grant — and cowork drew no such boundary. What it did is
/// narrower and duller: it applied no directory-changing action, and whatever
/// the worker can reach it could reach anyway. The schema and the refusal both
/// used to tell a caller otherwise, which is a claim about containment nobody
/// established.
///
/// The other decision is that the widest choice must be ASKED for. Omitting the
/// argument is refused rather than read as null, because a fallback nobody
/// types is a fallback people reach by accident.
///
/// Both live on surfaces only the built server has: the served schema, a
/// refusal message, and a rendered status. Reading them from anywhere else
/// would be reading what cowork meant rather than what a caller is handed.
@Suite
struct NoDirectoryActionWasAppliedJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private func configured() throws -> [String: String] {
        try stage.configured(
            stage.backend("reporter", running: try stage.script("reporter", "pwd")))
    }

    @Test func `an explicit null starts the worker and records no grant`() throws {
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "start wherever cowork is", "backend": "reporter",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: try configured())

        let status = try #require(replies[3]).text
        #expect(status.contains("verdict: succeeded"), "the dispatch starts")
        #expect(status.contains("workspace: none applied"),
                "an action cowork did not take, spelt out rather than omitted")
        #expect(!spokenOnStdout(status).isEmpty,
                "and the worker was somewhere — no directory was substituted for it")
    }

    @Test func `omitting the argument is refused rather than read as null`() throws {
        // The fallback here is the widest choice there is, so nobody should
        // reach it by saying nothing at all.
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "say nothing about where", "backend": "reporter"]) },
        ], environment: try configured())

        let answer = try #require(replies[2])
        #expect(answer.isError)
        #expect(answer.text.hasPrefix("refused: "), "the caller's to correct, not cowork's fault")
        #expect(answer.text == """
            refused: dispatch_start needs workspace as null, "provisioned", or an absolute path \
            beginning with "/"; relative and "~" paths are not expanded
            """, "the refusal pins the complete workspace union contract")
        #expect(answer.text.contains("relative and \"~\" paths are not expanded"),
                "the refusal says cowork will not reinterpret a refused path")
    }

    @Test func `the word unconfined reaches no caller-facing surface`() throws {
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .request(id: 2, method: "tools/list") },
            { _ in .call(id: 3, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "say nothing about where", "backend": "reporter"]) },
            { _ in .call(id: 4, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "start wherever cowork is", "backend": "reporter",
                          "workspace": NSNull()]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": identifier(replies[4]), "timeout_seconds": 20]) },
        ], environment: try configured())

        let served = try #require(replies[2])
        let schema = "\(try #require(served.tool("dispatch_start")))"
        #expect(schema.contains("Null applies no directory action"),
                "the schema describes what cowork does, not what the worker may reach")
        #expect(schema.contains("None is a sandbox"))
        #expect(schema.contains("or a claim about later locations"))

        for surface in [schema, try #require(replies[3]).text, try #require(replies[5]).text] {
            #expect(!surface.lowercased().contains("unconfined"),
                    "not the served schema, not a refusal, not the rendered line")
        }
    }
}
//: @use-case:end dispatch.start.an_absent_workspace_is_recorded_as_unconfined
