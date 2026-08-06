@testable import CoworkKit
import Foundation
import Testing

/// What a machine may spend keeping what its workers said.
///
/// Three numbers, because they are three different resources and one of them
/// cannot stand in for the others:
///
/// ```
///   live_bytes_per_source   what ONE channel may hold in memory while it runs
///   live_bytes_total        what every live capture on this machine may hold
///                           between them — a per-source bound times an
///                           unbounded dispatch count is not a process bound
///   sealed_bytes_total      what the sealed generations may occupy on disk
/// ```
///
/// They are refused at load rather than clamped, for the reason a row's ceiling
/// is: a user who wrote zero meant something, and cowork guessing which would be
/// a limit nobody chose. Every test below loads the coherent file first — a
/// build that refused EVERY retention table would otherwise pass the refusal
/// arms on a technicality while having no retention policy at all.
@Suite
struct RetentionBudgetTests {

    private func read(_ text: String) throws -> Configuration {
        try Configuration.read(try CoworkTOML.read(text))
    }

    private func budgets(perSource: String, total: String, sealed: String = "67108864") -> String {
        """
        [cli.x]
        executable = "/bin/sh"
        args = ["-c", "work"]
        task_delivery = "stdin_raw"

        [retention]
        live_bytes_per_source = \(perSource)
        live_bytes_total = \(total)
        sealed_bytes_total = \(sealed)
        """
    }

    private var coherent: String { budgets(perSource: "262144", total: "1048576") }

    @Test func `a coherent retention table is configuration cowork reads`() throws {
        // Without this the budgets exist only in the design: a file naming them
        // is refused outright, so the only machines that run are the ones with
        // no stated retention policy at all.
        #expect(throws: Never.self) { try read(coherent) }
    }

    @Test(arguments: ["0", "-1", "99999999999999999999"])
    func `a budget that bounds nothing is refused where it was written`(value: String) throws {
        #expect(throws: Never.self) { try read(coherent) }
        #expect(throws: (any Error).self) {
            try read(budgets(perSource: value, total: "1048576"))
        }
        #expect(throws: (any Error).self) {
            try read(budgets(perSource: "262144", total: value))
        }
        #expect(throws: (any Error).self) {
            try read(budgets(perSource: "262144", total: "1048576", sealed: value))
        }
    }

    @Test func `one source may not promise more than every source together`() throws {
        // The inequality that makes the aggregate bound real. Stated as a rule
        // and checked at load, rather than described as coherent and left to
        // whoever writes the file.
        #expect(throws: Never.self) { try read(coherent) }
        #expect(throws: (any Error).self) {
            try read(budgets(perSource: "2097152", total: "1048576"))
        }
    }

    @Test func `a retention key nobody declared is refused rather than ignored`() throws {
        // A misspelt budget takes effect as silence, which is the exact failure
        // the closed schema exists to prevent — and here it would take effect as
        // an unbounded one.
        #expect(throws: Never.self) { try read(coherent) }
        #expect(throws: (any Error).self) {
            try read("""
            [retention]
            live_bytes_per_source = 262144
            live_bytes_total = 1048576
            sealed_bytes_total = 67108864
            live_bytes_pre_source = 1
            """)
        }
    }
}
