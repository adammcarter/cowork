@testable import CoworkKit
import Foundation
import Testing

/// A budget cowork reads and nobody acts on.
///
/// `sealed_bytes_total` is parsed, validated, refused at load when it bounds
/// nothing — and then enforced by nothing at all, so sealed generations
/// accumulate until the disk runs out. `Configuration` says so about itself:
/// setting the key appends `parsedButNotPerformed`, which is the worst of the
/// three unimplemented kinds precisely because the row looks implemented from
/// every angle except the one that matters.
///
/// ```
///   live_bytes_per_source   performed — the ring is that size
///   live_bytes_total        performed — admission is refused past it
///   sealed_bytes_total      READ, AND ACTED ON BY NOBODY
/// ```
///
/// This suite is the smallest statement of what the purge slice is for: the
/// third line joins the first two. The two performed keys are in the same
/// parameterised test on purpose — a build that stopped reporting EVERY
/// unimplemented key would otherwise pass this on a technicality while
/// enforcing nothing.
@Suite
struct TheSealedCeilingIsPerformedTests {

    private func read(_ text: String) throws -> Configuration {
        try Configuration.read(try CoworkTOML.read(text))
    }

    /// A file that names every budget explicitly, so each key below is one a
    /// user really wrote rather than one cowork defaulted.
    private var everyBudgetNamed: String {
        """
        [cli.x]
        executable = "/bin/sh"
        args = ["-c", "work"]
        task_delivery = "stdin_raw"

        [retention]
        live_bytes_per_source = 262144
        live_bytes_total = 1048576
        sealed_bytes_total = 131072
        """
    }

    @Test(arguments: ["live_bytes_per_source", "live_bytes_total", "sealed_bytes_total"])
    func `no retention budget is read and then acted on by nobody`(key: String) throws {
        let configuration = try read(everyBudgetNamed)
        #expect(!configuration.unimplemented.contains(
            .parsedButNotPerformed(table: "retention", named: key)), """
        `retention.\(key)` is a bound the user wrote and cowork does not honour. A limit \
        reported back as unperformed is more honest than one silently ignored, and it is \
        still a machine running under no limit at all: \(configuration.unimplemented)
        """)
    }

    @Test func `a ceiling nobody named still bounds the sealed generations`() throws {
        // Absent is a machine that made no choice, never a machine that chose
        // no bound — so the standing ceiling has to be a real number, and the
        // enforcement has to reach a file with no `[retention]` table in it.
        let configuration = try read("""
        [cli.x]
        executable = "/bin/sh"
        args = ["-c", "work"]
        task_delivery = "stdin_raw"
        """)
        #expect(configuration.retention.sealedBytesTotal == 1 << 30)
        #expect(configuration.unimplemented.isEmpty, "\(configuration.unimplemented)")
    }
}
