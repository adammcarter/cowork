//: @use-case:dispatch.containment.a_row_cannot_change_what_runs_or_who_it_runs_as
import Foundation
import Testing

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
            { _ in .call(id: 2, "dispatch",
                         ["task": "say what you were given", "backend": "reporter",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": replies[2]?.text ?? "", "timeout_seconds": 20]) },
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

    @Test(arguments: ["PATH", "HOME", "USER", "LANG",
                      "DYLD_INSERT_LIBRARIES", "LD_PRELOAD", "COWORK_DISPATCH_ID"])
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
        let given = try whatTheWorkerGot(try reporter(declaring: [
            "HOMEBREW_PREFIX": "/opt/somewhere",
            "PATHOLOGY": "a-word-that-is-not-PATH",
            "LDAP_SERVER": "not-a-loader-variable",
            "COWORKING": "not-cowork-s-own-namespace",
        ]))

        #expect(given.contains("HOMEBREW_PREFIX=/opt/somewhere"))
        #expect(given.contains("PATHOLOGY=a-word-that-is-not-PATH"))
        #expect(given.contains("LDAP_SERVER=not-a-loader-variable"))
        #expect(given.contains("COWORKING=not-cowork-s-own-namespace"))
    }
}
//: @use-case:end dispatch.containment.a_row_cannot_change_what_runs_or_who_it_runs_as
