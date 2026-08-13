@testable import CoworkKit
import Foundation
import Testing

/// A verdict rule cowork accepts, records in the descriptor, and decides
/// nothing with.
///
/// `verdict` picks which reviewed rule says whether the work succeeded, and the
/// format has three spellings. Two of them reach a decision:
///
/// ```
///   exit_code         performed — the ending's own status is the verdict
///   declared_result   performed — `Registry.verdict` branches on it by name
///   stop_reason       READ, AND DECIDED WITH BY NOBODY
/// ```
///
/// `rg stopReason Sources/` finds exactly one line in the whole target: the
/// enum case itself. Nothing branches on it, so a row that declares it is
/// judged by the exit code — the default it wrote a line specifically to avoid.
/// Being judged by the wrong rule is survivable; being told nothing about it is
/// not, and this is the worst of the three unimplemented kinds for exactly the
/// reason `Configuration` already gives about `isolate` and a lonely
/// `standing_file`: the row looks implemented from every angle except the one
/// that matters. `stop_reason_field` — the key that would feed this very rule —
/// is already named in `cliKeysNotYetBuilt`. The VALUE is the half kept quiet.
///
/// The performed rules sit in the same parameterised test on purpose. A build
/// that reported every row, or every row that names the key at all, would
/// satisfy the stop-reason arm on a technicality while telling users their
/// working configuration is broken — and a report that fires for working rows
/// stops meaning anything. The expectation comes from an exhaustive `switch`,
/// so a fourth rule cannot be added to the format without someone stating which
/// side of that line it falls on.
@Suite
struct AVerdictRuleNobodyPerformsIsSaidOutLoudTests {

    /// Every spelling the format has. Hand-written because `VerdictRule` is a
    /// closed set with no `CaseIterable`; `isDecidedWith` below is the guard
    /// that a new case cannot slip past unjudged.
    private static let everyRule: [Descriptor.VerdictRule] =
        [.exitCode, .declaredResult, .stopReason]

    private static let reported = Configuration.Unimplemented
        .parsedButNotPerformed(table: "cli.x", named: "verdict")

    private func read(_ text: String) throws -> Configuration {
        try Configuration.read(try CoworkTOML.read(text))
    }

    /// One row, one `verdict` line, and nothing else in it that is reportable —
    /// so anything in `unimplemented` is there because of the rule and nothing
    /// standing beside it.
    private func rowDeclaring(_ rule: Descriptor.VerdictRule) throws -> Configuration {
        try read("""
        [cli.x]
        executable = "/bin/sh"
        args = ["-c", "work"]
        task_delivery = "stdin_raw"
        verdict = "\(rule.rawValue)"
        """)
    }

    /// Whether this build actually decides anything with the rule. Exhaustive
    /// on purpose: a fourth case stops this file compiling until someone says
    /// which of the two things it is.
    private static func isDecidedWith(_ rule: Descriptor.VerdictRule) -> Bool {
        switch rule {
        case .exitCode: true        // the ending's own status, and the default
        case .declaredResult: true  // `Registry.verdict` branches on it by name
        case .stopReason: false     // nothing in `Sources/` names it but the case
        }
    }

    @Test(arguments: everyRule)
    func `no verdict rule is read into the row and then decided with by nobody`(
        rule: Descriptor.VerdictRule
    ) throws {
        let configuration = try rowDeclaring(rule)
        let performed = Self.isDecidedWith(rule)
        let saidOutLoud = configuration.unimplemented.contains(Self.reported)
        let what = performed ? "a rule this build performs" : "a rule this build decides nothing with"
        let told = saidOutLoud ? "reports it as unperformed" : "reports nothing about it"

        #expect(saidOutLoud == !performed, """
        `verdict = "\(rule.rawValue)"` is \(what), and cowork \(told).

        Unsaid about an unperformed rule, a user reads back their own file, sees the rule they \
        chose sitting there, and believes the answer was judged by it when it was judged by the \
        exit code — the default that line exists to replace. Said about a rule that IS performed, \
        a working row is reported broken and the report stops carrying information at all.

        Reported for this row: \(configuration.unimplemented)
        """)
    }

    @Test func `a row that names no verdict rule is not reported against a line it never wrote`() throws {
        // Silence is not a choice a user made, and it is not unbuilt either:
        // absent means `exit_code`, which this build performs. Reporting it
        // would make the report a property of the KEY rather than of the value,
        // and every row in every file would carry it.
        let configuration = try read("""
        [cli.x]
        executable = "/bin/sh"
        args = ["-c", "work"]
        task_delivery = "stdin_raw"
        """)

        #expect(!configuration.unimplemented.contains(Self.reported), """
        A row that never wrote `verdict` is reported as having written something cowork cannot \
        perform. That is cowork inventing a fault in a file that has none, and it is how a list \
        of real unbuilt things becomes noise nobody reads: \(configuration.unimplemented)
        """)
    }

    @Test(arguments: everyRule)
    func `a verdict rule nobody performs is said out loud and never refused`(
        rule: Descriptor.VerdictRule
    ) throws {
        // The difference between the two refusals in this area, which is the
        // whole reason this is a report: `unknownVerdictRule` is for a spelling
        // the format does not have, and it takes the file down. `stop_reason` is
        // a real value of a real key — the row loads, runs, and is judged by
        // something other than what it asked for. Saying so must not turn into
        // refusing it, or `examples/config.toml` stops loading.
        let configuration = try rowDeclaring(rule)

        #expect(configuration.backends["x"]?.verdict == rule, """
        The row declaring `verdict = "\(rule.rawValue)"` did not come back with that rule on its \
        descriptor. An unbuilt value is said out loud, not thrown and not quietly dropped from \
        `backends` — a user who loses a working backend because cowork admitted a gap in itself \
        has been given a refusal dressed as honesty. Admitted: \
        \(configuration.backends.keys.sorted()), unrunnable: \
        \(configuration.unrunnableBackends.keys.sorted())
        """)
    }

    @Test func `the shipped example file says its stop-reason row is decided by nobody`() throws {
        // The fixture above is synthetic; this row is the specification. The
        // grok row in `examples/config.toml` declares `verdict = "stop_reason"`
        // under a comment that reads "the verdict is read from the field that
        // declares why generation stopped" — a claim about the shipped file that
        // this build does not honour and does not mention.
        //
        // NOTE for whoever makes this green: `ConfigurationTests.every key of
        // the real file is either read or named as unbuilt` asserts the exact
        // sorted list for this same file, and it does not yet contain this
        // entry. Extending that expected list is part of the fix, not a
        // weakening of it.
        let file = try Configuration.read(contentsOf: DescriptorTests.exampleConfigPath)

        #expect(file.unimplemented.contains(
            .parsedButNotPerformed(table: "cli.grok", named: "verdict")), """
        The file cowork ships as its own specification declares a verdict rule cowork does not \
        perform, and cowork reads it without a word. Every other unbuilt thing in that file is \
        named — `stop_reason_field`, the field this very rule would read, is named one line \
        below it. Reported: \(file.unimplemented.sorted())
        """)
    }
}
