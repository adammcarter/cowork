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

        // No file actions, and the child is told the number the channel already has.
        // A dup2 onto a fixed number is how this used to work, and it is the
        // measurement destroying its own evidence: whenever the marker happened to
        // occupy that number in the parent, the child's dup2 replaced the handle this
        // test looks for and the report read as a spawn that leaked nothing. Measured
        // at roughly one run in sixty once `StagingWindowTests` runs its spawn loop
        // alongside and low numbers start being recycled. An ordinary spawn with no
        // file actions at all is also the plainer control.
        let identifier = try spawnUncontained(
            executable: fixture, arguments: ["\(report.writeEnd)", "exit"], fileActions: [:])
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

    @Test("an uncontained spawn carries the parent's ignored disposition across exec, and the report shows it")
    func anInheritedIgnoredDispositionIsVisible() throws {
        let fixture = try ChildFixture.path()
        let report = try RawPipe()
        defer { report.closeBothEnds() }
        let write = report.writeEnd

        // Both states arranged deliberately, and arranged differently for two
        // signals: SIGTERM is blocked *and* ignored, SIGUSR2 is only blocked. A
        // report that cannot tell the two apart cannot support the claim SpawnTests
        // makes, which is about the disposition alone.
        let identifier = try withSignalIgnoredByThisProcess(SIGTERM) {
            try withEveryMaskableSignalBlockedOnThisThread { () throws -> pid_t in
                try spawnUncontained(
                    executable: fixture, arguments: ["3", "exit"], fileActions: [3: write])
            }
        }
        defer { killAndReap(identifier) }

        let observed = try readReport(from: report.readEnd)
        #expect(observed.ignoredSignals.contains(SIGTERM),
                """
                a spawn with no SETSIGDEF did not carry the parent's ignored SIGTERM into the \
                child. Then the disposition tests in SpawnTests are reading an absence they \
                would have read anyway, and this fixture cannot see the second door onto \
                ledger A10 at all.
                """)
        #expect(!observed.ignoredSignals.contains(SIGUSR2),
                """
                the child reports SIGUSR2 ignored and nobody ignored it — it was only blocked. \
                A report that calls every blocked signal ignored distinguishes nothing, and \
                'SIGTERM is not ignored' would then be a claim about the parser.
                """)
        #expect(observed.blockedSignals.contains(SIGUSR2),
                """
                SIGUSR2 was blocked on the spawning thread and did not arrive blocked, so the \
                foil for the assertion above is not in place and that assertion is satisfied \
                by an arrangement that never happened.
                """)
        #expect(try waitForEnding(of: identifier) == .exited(0))
    }

    /// The staging-window test in `StagingWindowTests` reads an *absence*: a marked
    /// descriptor that must not be in an unrelated child's report. Absence is the
    /// reading this suite exists to distrust, and it needs two things proved before
    /// it means anything.
    ///
    /// First, that marking a descriptor close-on-exec genuinely keeps it out of that
    /// report — otherwise the absence is a property of the flag being unobservable
    /// rather than of the flag being honoured. Second, that a copy which *lost* the
    /// flag does arrive, because that is the only event the staging-window test can
    /// ever catch, and a report that could not show it would go green against the
    /// leak it was written to find.
    ///
    /// The two copies are made side by side with the same call and different
    /// constants, so what separates them is exactly the one bit the defect turns on:
    /// `F_DUPFD` gives a copy born unmarked, `F_DUPFD_CLOEXEC` gives one born marked.
    /// Both refer to the identical open file, so the report cannot be passing this by
    /// recognising the file rather than the descriptor.
    @Test("the report tells a descriptor that stays home from an F_DUPFD copy of it that lost the flag")
    func aCopyThatLostItsCloseOnExecFlagIsVisible() throws {
        let fixture = try ChildFixture.path()

        let marked = try temporaryFile()
        defer { close(marked.descriptor); try? FileManager.default.removeItem(atPath: marked.path) }
        try markCloseOnExec(marked.descriptor)
        let markedIdentity = try identity(of: marked.descriptor)

        // Never marked, never copied. Its presence in every report below is what says
        // the witness inherited anything at all.
        let foil = try temporaryFile()
        defer { close(foil.descriptor); try? FileManager.default.removeItem(atPath: foil.path) }
        let foilIdentity = try identity(of: foil.descriptor)

        // No file actions anywhere below, and the child is told the number its channel
        // already has. A dup2 onto a fixed number would delete whichever of these two
        // files happened to be sitting on it, and an absence the measurement created
        // is indistinguishable here from the absence the test is claiming.
        func whatAnOrdinarySpawnInherits() throws -> Set<ChildReport.DescriptorIdentity> {
            let channel = try RawPipe()
            defer { channel.closeBothEnds() }
            let identifier = try spawnUncontained(
                executable: fixture, arguments: ["\(channel.writeEnd)", "exit"], fileActions: [:])
            defer { killAndReap(identifier) }
            let observed = try readReport(from: channel.readEnd)
            #expect(observed.identities.contains(foilIdentity),
                    """
                    the witness did not inherit the unmarked foil, so it inherited nothing and \
                    every absence read from this report is an absence of observation.
                    """)
            return observed.identities
        }

        // Each copy is opened, measured and closed exactly once, on one path, before
        // the next witness is spawned. A descriptor closed here and again in a blanket
        // cleanup would close whatever number the process had reused in between —
        // the hazard the SIGPIPE test in `SpawnTests` names, and the one that a suite
        // churning descriptors on a background thread turns into a stolen pipe.
        func whatTravelsAlongside(_ command: CInt) throws -> Set<ChildReport.DescriptorIdentity> {
            let copy = fcntl(marked.descriptor, command, 20)
            guard copy >= 0 else {
                throw FixtureError.systemCallFailed("fcntl(\(command)) on the marked file", errno: errno)
            }
            let flags = fcntl(copy, F_GETFD)
            defer { close(copy) }
            #expect((flags & FD_CLOEXEC != 0) == (command == F_DUPFD_CLOEXEC),
                    """
                    fcntl command \(command) gave a copy whose close-on-exec flag reads \
                    \(flags & FD_CLOEXEC), which is not what the constant means. The two cases \
                    below then differ in nothing.
                    """)
            return try whatAnOrdinarySpawnInherits()
        }

        let alone = try whatAnOrdinarySpawnInherits()
        #expect(!alone.contains(markedIdentity),
                """
                a descriptor marked FD_CLOEXEC reached an ordinary spawn's child anyway. Then \
                the staging-window test's assertion is not about close-on-exec at all.
                """)

        let besideAnUnmarkedCopy = try whatTravelsAlongside(F_DUPFD)
        #expect(besideAnUnmarkedCopy.contains(markedIdentity),
                """
                an F_DUPFD copy of a marked descriptor did not travel to an ordinary spawn's \
                child. Then this suite cannot see a cleared close-on-exec flag at all, and the \
                staging-window test is green whatever `spawn` does with F_DUPFD.
                """)

        let besideAMarkedCopy = try whatTravelsAlongside(F_DUPFD_CLOEXEC)
        #expect(!besideAMarkedCopy.contains(markedIdentity),
                """
                the same file copied with F_DUPFD_CLOEXEC travelled anyway. The observation \
                above is then recognising an open file rather than a descriptor's flag, and it \
                would report a leak against a build that had none.
                """)
    }

    /// `EmbeddedNULTests` reads two absences: no process running its witness image is in
    /// this process's child table, and no report arrived on the channel it declared.
    /// Absence is the reading this suite exists to distrust, and these two are worse
    /// than most — a census that always came back empty, or a channel nothing could ever
    /// be heard on, would be green against precisely the build those tests were written
    /// to catch, one that spawns a child and then throws.
    ///
    /// So: hold two children alive at once, one running the witness image and one
    /// running the ordinary fixture, and require the census to see the first, refuse the
    /// second, and forget the first once it has been reaped. The pair is what makes the
    /// filter a filter. Without the ordinary child, "the census sees the witness" is also
    /// satisfied by a census that lists every child this process has — and *that* census
    /// would be red on every NUL test forever, because sibling suites spawn children
    /// continuously and would each be mistaken for a leak.
    ///
    /// The report is read on `EmbeddedNULTests.reportBudget`, starting the instant after
    /// the spawn returned, because that is the only arrangement in which the budget is
    /// proved rather than hoped for. A budget too short to hear a child that really ran
    /// is a red here instead of a silent green there.
    @Test("the child census sees a witness process, tells it from an ordinary one, and forgets it when it is reaped")
    func theChildCensusSeesAProcessThisSuiteMade() throws {
        let fixture = try ChildFixture.path()
        let witness = try ChildFixture.attributableCopy()

        let witnessChannel = try RawPipe()
        defer { witnessChannel.closeBothEnds() }
        let witnessIdentifier = try spawnUncontained(
            executable: witness.path,
            arguments: ["\(witnessChannel.writeEnd)", "hold"],
            fileActions: [:])
        // Reaped by name below so the census can be asked what it does with a child that
        // has gone. The flag is here because reaping one pid twice is how a test starts
        // waiting on whatever the kernel re-issued that number to.
        var witnessReaped = false
        defer { if !witnessReaped { killAndReap(witnessIdentifier) } }

        let heard = try? readReport(from: witnessChannel.readEnd,
                                    within: EmbeddedNULTests.reportBudget)
        #expect(heard?.processIdentifier == witnessIdentifier,
                """
                a child that really was spawned did not write a report within \
                \(EmbeddedNULTests.reportBudget)s of the spawn returning. Then the NUL tests' \
                second detector hears nothing whatever the primitive does, and 'no child ran' \
                is a claim about the budget rather than about the spawn.
                """)

        let ordinaryChannel = try RawPipe()
        defer { ordinaryChannel.closeBothEnds() }
        let ordinaryIdentifier = try spawnUncontained(
            executable: fixture, arguments: ["\(ordinaryChannel.writeEnd)", "hold"], fileActions: [:])
        defer { killAndReap(ordinaryIdentifier) }
        _ = try readReport(from: ordinaryChannel.readEnd)

        let named = try childProcesses(runningImageNamed: witness.name)
        #expect(named.contains(witnessIdentifier),
                """
                the census did not see a process this test spawned and is still holding alive. \
                Then every 'no process was made' result in EmbeddedNULTests is an absence of \
                observation, and a spawn that ignores the refusal entirely passes them all.
                """)
        #expect(!named.contains(ordinaryIdentifier),
                """
                the census attributed the ordinary fixture's child to the witness image. It is \
                then not a filter at all, and the NUL tests would read every child a sibling \
                suite spawns as a process their own call leaked.
                """)
        #expect(try childProcesses().contains(ordinaryIdentifier),
                """
                the unfiltered census cannot see a live child of this process either, so the \
                absence above is an absence of observation rather than of attribution and it \
                proves nothing about the filter.
                """)

        killAndReap(witnessIdentifier)
        witnessReaped = true
        #expect(!(try childProcesses(runningImageNamed: witness.name).contains(witnessIdentifier)),
                """
                the census still reports a process that has been killed and reaped. A census \
                that cannot say 'gone' can only ever say 'leaked', and the NUL tests would be \
                red against a correct build.
                """)
    }

    @Test("a report that cannot be fully read is an error, never an empty observation")
    func aTruncatedReportThrowsRatherThanReadingAsEmpty() throws {
        #expect(throws: FixtureError.self) {
            _ = try ChildReport.parse("begin 1\npid 5\nscanned 4096\nargs 0\nenvs 0\nfds 0\nsigs 0\nigns 0\n")
        }
        #expect(throws: FixtureError.self) {
            _ = try ChildReport.parse(
                "begin 1\npid 5\nscanned 4096\nargs 0\nenvs 0\nfds 2\nsigs 0\nigns 0\nend\n")
        }
        #expect(throws: FixtureError.self) {
            _ = try ChildReport.parse(
                "begin 1\npid 5\nscanned 4096\nargs 0\nenvs 0\nfds 0\nsigs 1\nsig SIGTERM\nigns 0\nend\n")
        }
        // The disposition section is counted like every other one, so a child that
        // announces an ignored signal and does not name it cannot read as a child
        // that ignores nothing.
        #expect(throws: FixtureError.self) {
            _ = try ChildReport.parse(
                "begin 1\npid 5\nscanned 4096\nargs 0\nenvs 0\nfds 0\nsigs 0\nigns 1\nend\n")
        }
        #expect(throws: FixtureError.self) {
            _ = try ChildReport.parse("Signals.SIGTERM\n")
        }
    }
}
