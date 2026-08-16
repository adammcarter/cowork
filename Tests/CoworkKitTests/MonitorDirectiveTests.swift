@testable import CoworkKit
import Foundation
import Testing

/// The monitor command is one cowork-minted control line. A dispatch id is
/// caller-recoverable history and may contain shell syntax, so it is never one
/// of the command's ingredients.
///
/// **Why these tests now stage a records root.** A command is minted only where
/// there is a mirror to watch: `MonitorDirective.rendered(for:)` answers `nil`
/// when `.monitors/<token>` does not resolve, so cowork never instructs a caller
/// to run something it has established cannot work. Every case here is about a
/// LIVE dispatch that IS watchable, so each stages the token file that makes it
/// one — under a temporary `COWORK_RECORDS`, which is the root `rendered(for:)`
/// resolves against.
///
/// The staging exists to keep these two assertions asking what they always
/// asked. Without it they would read zero lines and pass for a reason that has
/// nothing to do with either rule, and the second of them is the observable that
/// keeps a hostile dispatch id out of argv. `.serialized` because the records
/// root is set process-wide and two cases staging different roots at once would
/// each be measuring the other's.
@Suite(.serialized)
struct MonitorDirectiveTests {
    private static let hostileIDs = [
        "d_semicolon; touch /tmp/cowork-must-not-exist",
        "d_newline\nmonitor: /bin/false",
        "d_substitution$(touch /tmp/cowork-must-not-exist)",
        "d_backtick`touch /tmp/cowork-must-not-exist`",
        "d_quote'quoted",
        "d_pipe|touch /tmp/cowork-must-not-exist",
    ]

    /// ONE root for the whole suite, and every case stages its own token into
    /// it. A root per case would have two cases setting `COWORK_RECORDS` to
    /// different values at once, each rendering against the other's and failing
    /// in a way that looks exactly like the rule being broken. Every case
    /// setting the SAME value cannot race, whatever the runner schedules.
    private static let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("cowork-monitor-directive-\(UUID().uuidString)")

    /// A live, WATCHABLE dispatch rendered against a records root that really
    /// holds its token — the state every case in this suite is about.
    ///
    /// Staged through `MonitorDirective.token(for:)` rather than a spelling
    /// written out here, because the file has to be the one `rendered(for:)`
    /// will look for. What is asserted below never depends on the token being
    /// right: the claim is that the DISPATCH ID does not reach argv, and that
    /// holds however the token is spelled.
    private func rendered(id: String = "d_ordinary") throws -> String {
        let root = Self.root
        let monitors = root.appendingPathComponent(".monitors")
        try FileManager.default.createDirectory(at: monitors, withIntermediateDirectories: true)
        try id.write(to: monitors.appendingPathComponent(
            MonitorDirective.token(for: DispatchID(value: id))),
                     atomically: true, encoding: .utf8)

        // SET AND LEFT SET, deliberately. Restoring it is the one teardown that
        // would race a case still rendering, and there is nothing to gain:
        // `rendered(for:)` is the only reader of this variable in CoworkKit, and
        // every other suite's dispatch renders the same either way — its token
        // is under neither this root nor the default one. Pointing at a
        // temporary root is in fact the safer resting state, because the
        // unset default is the developer's real `~/.cowork/dispatches`.
        //
        // The token file IS cleaned up; the shared root is left to the
        // temporary directory.
        setenv("COWORK_RECORDS", root.path, 1)
        defer {
            try? FileManager.default.removeItem(at: monitors.appendingPathComponent(
                MonitorDirective.token(for: DispatchID(value: id))))
        }

        return DispatchStatus(id: DispatchID(value: id), backend: "helper", task: "work",
                              workspace: nil, state: .running, verdict: nil,
                              containment: .pending, outputSettlement: .pending,
                              output: nil, session: nil, standing: nil, continuation: nil).rendered
    }

    private func monitorLines(in text: String) -> [Substring] {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { $0.hasPrefix("monitor: ") }
    }

    @Test func `a live dispatch renders exactly one monitor directive`() throws {
        let lines = monitorLines(in: try rendered())

        #expect(lines.count == 1,
                "zero strands the caller; two means neither command can be trusted")
    }

    @Test(arguments: hostileIDs)
    func `the command is independent of every constructible dispatch id`(_ id: String) throws {
        let lines = monitorLines(in: try rendered(id: id))

        #expect(lines.count == 1)
        #expect(lines.first.map { !$0.contains(id) } == true,
                "the opaque monitor token, never the dispatch id, crosses into argv")
    }
}
