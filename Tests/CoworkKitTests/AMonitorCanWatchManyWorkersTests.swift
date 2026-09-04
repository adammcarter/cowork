import Testing
@testable import CoworkKit

/// ONE MONITOR, MANY WORKERS — the grammar, decided before anything is watched.
///
/// The command took one token because there was one shape of watch. An agent
/// running five lanes had five shells to look at, or looked at none, and the
/// second is what actually happened. So the tokens are a LIST and a session is a
/// flag, and every fault below is refused by name rather than resolved on the
/// caller's behalf: a command that quietly watched three of the four dispatches
/// it was given is worse than one that would not start.
@Suite struct AMonitorCanWatchManyWorkersTests {
    private func parsed(_ arguments: [String]) -> MonitorInvocation? {
        guard case let .invocation(asked) = MonitorInvocation.parse(arguments) else { return nil }
        return asked
    }

    @Test func `one token still parses exactly as it always did`() {
        let asked = parsed(["monitor", "TOKEN", "--records", "/tmp/r"])
        #expect(asked?.tokens == ["TOKEN"])
        #expect(asked?.token == "TOKEN")
        #expect(asked?.root == "/tmp/r")
        #expect(asked?.session == nil)
        // And says nothing extra on its lines: one named dispatch is what every
        // line is already about.
        #expect(asked?.naming == false)
    }

    @Test func `several tokens are watched together, and each line names its dispatch`() {
        let asked = parsed(["monitor", "A", "B", "C", "--records", "/tmp/r", "--for", "60s"])
        #expect(asked?.tokens == ["A", "B", "C"])
        #expect(asked?.naming == true)
        #expect(asked?.bound == 60)
    }

    @Test func `a session names every dispatch it started rather than any of them`() {
        let asked = parsed(["monitor", "--session", "s_1", "--records", "/tmp/r"])
        #expect(asked?.session == "s_1")
        #expect(asked?.tokens.isEmpty == true)
        #expect(asked?.token == nil)
        #expect(asked?.naming == true)
    }

    /// Every one of these is a caller who believes they asked for something,
    /// and none of them is recovered by cowork choosing.
    @Test(arguments: [
        // A session AND tokens: two answers to the one question this command
        // asks, and choosing either would be doing something other than asked.
        ["monitor", "A", "--session", "s_1", "--records", "/tmp/r"],
        // Neither: nothing named is nothing to watch.
        ["monitor", "--records", "/tmp/r"],
        // The same dispatch twice. A caller who named two believes they are
        // watching two.
        ["monitor", "A", "A", "--records", "/tmp/r"],
        // No records root at all.
        ["monitor", "A"],
        // An empty session.
        ["monitor", "--session", "", "--records", "/tmp/r"],
        // A session said twice, resolved by neither first nor last.
        ["monitor", "--session", "s_1", "--session", "s_2", "--records", "/tmp/r"],
        // A root said twice.
        ["monitor", "A", "--records", "/tmp/r", "--records", "/tmp/other"],
        // A flag this build does not serve, refused by name.
        ["monitor", "A", "--records", "/tmp/r", "--follow", "yes"],
    ])
    func `a command that means two things, or nothing, is refused`(_ arguments: [String]) {
        #expect(MonitorInvocation.parse(arguments) == .usage, "\(arguments)")
    }

    /// The records root may be given before the tokens are exhausted only in the
    /// one order the command mints. Positional first, flags after.
    @Test func `the root may be named after the tokens in any flag order`() {
        let asked = parsed(["monitor", "A", "B", "--emit", "jsonl", "--records", "/tmp/r"])
        #expect(asked?.tokens == ["A", "B"])
        #expect(asked?.root == "/tmp/r")
        #expect(asked?.emit == .jsonl)
    }
}
