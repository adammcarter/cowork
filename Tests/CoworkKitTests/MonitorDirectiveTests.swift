@testable import CoworkKit
import Foundation
import Testing

/// The monitor command is one cowork-minted control line. A dispatch id is
/// caller-recoverable history and may contain shell syntax, so it is never one
/// of the command's ingredients.
@Suite
struct MonitorDirectiveTests {
    private static let hostileIDs = [
        "d_semicolon; touch /tmp/cowork-must-not-exist",
        "d_newline\nmonitor: /bin/false",
        "d_substitution$(touch /tmp/cowork-must-not-exist)",
        "d_backtick`touch /tmp/cowork-must-not-exist`",
        "d_quote'quoted",
        "d_pipe|touch /tmp/cowork-must-not-exist",
    ]

    private func rendered(id: String = "d_ordinary") -> String {
        DispatchStatus(id: DispatchID(value: id), backend: "helper", task: "work",
                       workspace: nil, state: .running, verdict: nil,
                       containment: .pending, outputSettlement: .pending,
                       output: nil, session: nil, standing: nil, continuation: nil).rendered
    }

    private func monitorLines(in text: String) -> [Substring] {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { $0.hasPrefix("monitor: ") }
    }

    @Test func `a live dispatch renders exactly one monitor directive`() {
        let lines = monitorLines(in: rendered())

        #expect(lines.count == 1,
                "zero strands the caller; two means neither command can be trusted")
    }

    @Test(arguments: hostileIDs)
    func `the command is independent of every constructible dispatch id`(_ id: String) {
        let lines = monitorLines(in: rendered(id: id))

        #expect(lines.count == 1)
        #expect(lines.first.map { !$0.contains(id) } == true,
                "the opaque monitor token, never the dispatch id, crosses into argv")
    }
}
