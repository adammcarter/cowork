import Darwin
import Foundation
import Testing

/// Checks that the instrument can see the defects it is pointed at.
///
/// These test the fixture and the parser, not `Platform`, and they exist because the
/// suite they replace did not have them. Two of its sibling suites nearly shipped
/// worthless for the same underlying reason: the observation came out empty, and
/// "empty" satisfies every assertion of the form *the child held nothing extra*. One
/// was a stand-in process that exited before it could be looked at; the other was a
/// fixture printing `Signals.SIGTERM` at a parser that wanted `15`.
///
/// So: spawn the fixture the way the old build spawned everything — no
/// `CLOEXEC_DEFAULT`, no `SETSIGMASK` — and require the report to show both defects.
/// A green run of `SpawnTests` means something only if these are green too.
@Suite("the instrument detects the defects it is pointed at", .serialized)
struct InstrumentCalibrationTests {
    @Test("an uncontained spawn leaks an undeclared descriptor, and the report shows it")
    func aLeakedDescriptorIsVisible() throws {
        let fixture = try ChildFixture.path()
        let report = try RawPipe()
        defer { report.closeBothEnds() }
        let marker = try temporaryFile()
        defer { close(marker.descriptor); try? FileManager.default.removeItem(atPath: marker.path) }
        let stranger = try identity(of: marker.descriptor)

        let identifier = try spawnUncontained(
            executable: fixture, arguments: ["3", "exit"], fileActions: [3: report.writeEnd])
        defer { killAndReap(identifier) }

        let observed = try readReport(from: report.readEnd)
        #expect(observed.identities.contains(stranger),
                """
                a spawn with no CLOEXEC_DEFAULT did not leak the parent's undeclared file. \
                Then this suite cannot see a leak at all, and every 'the child holds exactly \
                what it was given' result in SpawnTests is decoration.
                """)
        #expect(observed.openDescriptors.count > 1,
                "the child reported \(observed.openDescriptors.sorted()) — an uncontained spawn holds more than that")
        #expect(try waitForEnding(of: identifier) == .exited(0))
    }

    @Test("an uncontained spawn inherits the spawning thread's blocked signals, and the report shows them")
    func anInheritedSignalMaskIsVisible() throws {
        let fixture = try ChildFixture.path()
        let report = try RawPipe()
        defer { report.closeBothEnds() }
        let write = report.writeEnd

        let identifier = try withEveryMaskableSignalBlockedOnThisThread { () throws -> pid_t in
            try spawnUncontained(
                executable: fixture, arguments: ["3", "exit"], fileActions: [3: write])
        }
        defer { killAndReap(identifier) }

        let observed = try readReport(from: report.readEnd)
        #expect(observed.blockedSignals.contains(SIGTERM),
                """
                a spawn with no SETSIGMASK did not pass on a blocked SIGTERM. Then the mask \
                test in SpawnTests is reading an empty set it would have read anyway, which \
                is precisely how the previous build's signal fixture passed against workers \
                that could not hear SIGTERM.
                """)
        #expect(observed.blockedSignals.count > 10,
                "only \(observed.blockedSignals.sorted()) came back from a thread with every maskable signal blocked")
        #expect(try waitForEnding(of: identifier) == .exited(0))
    }

    @Test("a report that cannot be fully read is an error, never an empty observation")
    func aTruncatedReportThrowsRatherThanReadingAsEmpty() throws {
        #expect(throws: FixtureError.self) {
            _ = try ChildReport.parse("begin 1\npid 5\nscanned 4096\nargs 0\nenvs 0\nfds 0\nsigs 0\n")
        }
        #expect(throws: FixtureError.self) {
            _ = try ChildReport.parse("begin 1\npid 5\nscanned 4096\nargs 0\nenvs 0\nfds 2\nsigs 0\nend\n")
        }
        #expect(throws: FixtureError.self) {
            _ = try ChildReport.parse(
                "begin 1\npid 5\nscanned 4096\nargs 0\nenvs 0\nfds 0\nsigs 1\nsig SIGTERM\nend\n")
        }
        #expect(throws: FixtureError.self) {
            _ = try ChildReport.parse("Signals.SIGTERM\n")
        }
    }
}
