import Foundation
import Testing
@testable import CoworkKit

// ─────────────────────────────────────────────────────────────────────────────
//  THE ARGV CONTRACT: three knobs, and one thing no knob can turn off
// ─────────────────────────────────────────────────────────────────────────────
//
// `monitor` grew from a fixed shape — exactly four or six arguments in exactly
// one order — into a command other programs are meant to build on. A panel, a
// script, a status bar: each wants a different cadence and a different subset,
// and none of them should have to parse prose to get it.
//
//   --every <duration>      how often progress is stated      (default 60s)
//   --include <classes>     which progress facts are stated   (default all)
//   --emit text|jsonl       how they are encoded              (default text)
//
// THE GUARANTEE THAT SURVIVES ALL THREE. This stream's own first line tells its
// reader never to filter it, or an ending can be lost — and `--include` is a
// filter. So the classes it governs are PROGRESS only. Every ending, every
// verdict, every fault, and the demand that a waiting worker makes of its
// caller are stated whatever was asked for. A flag that could silence an ending
// would hand somebody a way to build a monitor that misses the one thing a
// monitor is for.
//
// Parsed as a VALUE, outside the watching loop, for the reason the exit
// decision moved out this morning: a rule that only exists inside a loop is a
// rule only a running dispatch can test.
@Suite struct AMonitorInvocationIsParsedNotGuessedTests {
    private let base = ["monitor", "TOKEN", "--records", "/records"]

    private func parsed(_ arguments: [String]) -> MonitorInvocation? {
        guard case let .invocation(value) = MonitorInvocation.parse(arguments) else { return nil }
        return value
    }

    // MARK: What an unadorned command still means

    /// The shape cowork itself mints, unchanged. Every default is the behaviour
    /// that shipped, so an agent reading this stream today sees the same bytes
    /// after the knobs exist as before them.
    @Test func `the minted command keeps every default it had`() throws {
        let invocation = try #require(parsed(base))
        #expect(invocation.token == "TOKEN")
        #expect(invocation.root == "/records")
        #expect(invocation.bound == nil, "unbounded is the default: it watches to the ending")
        #expect(invocation.every == 60)
        #expect(invocation.include == MonitorFact.progress, "every progress class, by default")
        #expect(invocation.emit == .text)
    }

    /// The bounded form, still spelled the one narrow way it always was.
    @Test func `the bounded form still parses, and only in seconds`() throws {
        #expect(parsed(base + ["--for", "60s"])?.bound == 60)
        #expect(parsed(base + ["--for", "0s"])?.bound == 0)
        #expect(parsed(base + ["--for", "60"]) == nil, "a bare number names no unit")
        #expect(parsed(base + ["--for", "1m"]) == nil, "seconds is the only spelling cowork mints")
        #expect(parsed(base + ["--for", "-1s"]) == nil, "a bound cannot be in the past")
    }

    // MARK: Cadence

    @Test(arguments: [("1s", 1.0), ("0.5s", 0.5), ("60s", 60.0), ("3600s", 3600.0)])
    func `a cadence is taken in the same spelling as a bound`(text: String, seconds: Double) {
        #expect(parsed(base + ["--every", text])?.every == seconds)
    }

    /// Zero would spin the progress line as fast as the poll and drown the
    /// events between them, so it is refused rather than clamped: a caller who
    /// asked for it meant something, and cowork guessing which is worse than
    /// saying no.
    @Test(arguments: ["0s", "-1s", "1", "1m", "", "s"])
    func `a cadence cowork cannot honour is refused rather than corrected`(text: String) {
        #expect(parsed(base + ["--every", text]) == nil)
    }

    // MARK: Selection

    @Test func `include takes a comma-separated set, in any order, without repeats mattering`() {
        #expect(parsed(base + ["--include", "output"])?.include == [.output])
        #expect(parsed(base + ["--include", "output,mirror"])?.include == [.output, .mirror])
        #expect(parsed(base + ["--include", "mirror,output"])?.include == [.output, .mirror])
        #expect(parsed(base + ["--include", "output,output"])?.include == [.output])
        #expect(parsed(base + ["--include", "state,output,mirror"])?.include == MonitorFact.progress)
    }

    /// `none` is a word rather than an empty value, because an empty value is
    /// what a shell produces from an unset variable — and a caller who silenced
    /// every progress class by accident would watch a stream that looks wedged.
    @Test func `none is spelled out, and an empty selection is refused`() {
        #expect(parsed(base + ["--include", "none"])?.include == [])
        #expect(parsed(base + ["--include", ""]) == nil)
        #expect(parsed(base + ["--include", ","]) == nil)
        #expect(parsed(base + ["--include", "none,output"]) == nil, "none is not a member")
    }

    /// A class this build does not serve is refused BY NAME rather than ignored.
    /// A typo that silently selected nothing is the failure a closed vocabulary
    /// exists to prevent: the caller sees a quiet stream and blames the worker.
    @Test(arguments: ["endings", "verdict", "everything", "all", "Output", "out put"])
    func `a class this build does not serve is refused rather than ignored`(name: String) {
        #expect(parsed(base + ["--include", name]) == nil)
    }

    // MARK: Encoding

    @Test func `an encoding is chosen from a closed set`() {
        #expect(parsed(base + ["--emit", "text"])?.emit == .text)
        #expect(parsed(base + ["--emit", "jsonl"])?.emit == .jsonl)
        #expect(parsed(base + ["--emit", "json"]) == nil, "jsonl is one object per line, not one document")
        #expect(parsed(base + ["--emit", "JSONL"]) == nil)
        #expect(parsed(base + ["--emit", ""]) == nil)
    }

    // MARK: The shape of the command itself

    @Test func `the knobs compose, in any order after the records root`() throws {
        let every = try #require(parsed(base + ["--emit", "jsonl", "--every", "1s",
                                                "--include", "output"]))
        let other = try #require(parsed(base + ["--include", "output", "--every", "1s",
                                                "--emit", "jsonl"]))
        #expect(every == other)
        #expect(every.every == 1)
        #expect(every.include == [.output])
        #expect(every.emit == .jsonl)
    }

    @Test(arguments: [
        [],
        ["monitor"],
        ["monitor", "TOKEN"],
        ["monitor", "TOKEN", "--records"],
        ["watch", "TOKEN", "--records", "/records"],
        ["monitor", "TOKEN", "--root", "/records"],
        ["monitor", "--records", "/records"],
    ])
    func `a command missing what it needs is a usage fault`(arguments: [String]) {
        #expect(parsed(arguments) == nil)
    }

    @Test func `a flag this build does not serve is refused rather than skipped`() {
        #expect(parsed(base + ["--colour"]) == nil)
        #expect(parsed(base + ["--every"]) == nil, "a flag with no value")
        #expect(parsed(base + ["--every", "1s", "--every", "2s"]) == nil, "said twice, meaning unclear")
    }

    /// A records root is taken as given — a caller naming a path cowork cannot
    /// open is answered by the reader, not by the parser, because "no such
    /// directory" and "this argument is malformed" are different faults and a
    /// caller fixes them in different places.
    @Test func `a records root is not judged by the parser`() {
        #expect(parsed(["monitor", "TOKEN", "--records", "/no/such/place"])?.root == "/no/such/place")
    }
}
