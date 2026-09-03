import CoworkKit
import Darwin
import Foundation
import Testing

/// The journey for
/// `dispatch.workspace.a_refusal_before_the_worker_starts_leaves_nothing_behind`.
///
/// A missing executable reaches the real spawn seam after cowork has persisted
/// the dispatch and provisioned its directory. The failed dispatch must keep
/// the launch failure as its cause while rolling that directory all the way
/// back out of the live, quarantine, and reclaiming namespaces.
@Suite
struct APreSpawnRefusalLeavesNoDirectoryJourney {
    private let stage: JourneyStage
    private let records: URL
    private let workspaces: URL
    private let canary = "/tmp/cowork-must-not-exist"

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
        workspaces = records.appendingPathComponent("workspaces", isDirectory: true)
    }

    private func configured() throws -> [String: String] {
        try stage.configured("""
        [cli.absent]
        executable = "\(stage.path("no-such-worker"))"
        args = []
        task_delivery = "stdin_raw"
        verdict = "exit_code"

        """)
    }

    private func entries(in directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
    }

    private func directories(in directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isDirectoryKey]
        ).filter {
            try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        }.map(\.lastPathComponent).sorted()
    }

    /// One spelling of a path, so a `/var` and a `/private/var` form of the same
    /// directory cannot make an assertion fail for a reason about naming.
    private func real(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    private enum StagingFault: Error { case cannotIdentify(String) }

    /// What the reclaim protocol means by a directory's identity, read the way
    /// the protocol itself reads it — `lstat`, and the device narrowed through
    /// `UInt32` exactly as `WorkspaceRoot` narrows it.
    ///
    /// Taken off the staged directory rather than invented, so an arm that
    /// stages a WRONG NAME is wrong about the name and nothing else.
    private func identity(of path: URL) throws -> (device: UInt64, inode: UInt64) {
        var attributes = stat()
        guard lstat(path.path, &attributes) == 0 else {
            throw StagingFault.cannotIdentify(path.path)
        }
        return (UInt64(UInt32(bitPattern: attributes.st_dev)), UInt64(attributes.st_ino))
    }

    /// The durable condemnation a crashed reclaim leaves behind: a record FILE
    /// keyed by the detached entry's own name, carrying a `leaf` that names the
    /// tree again and the identity that tree actually has.
    ///
    /// The two names are independent statements. The filename is how the sweep
    /// FINDS the record; the `leaf` inside is what it checks the record against,
    /// and staging them apart is the only way to make that check decide anything.
    private func condemn(_ entry: String, naming leaf: String, identifying tree: URL) throws {
        let (device, inode) = try identity(of: tree)
        let record: [String: Any] = ["leaf": leaf,
                                     "identity": ["device": device, "inode": inode]]
        try JSONSerialization.data(withJSONObject: record)
            .write(to: workspaces.appendingPathComponent(".workspace-condemn.\(entry)"))
    }

    /// A run of identifiers where each is a dash-delimited prefix of the next.
    private func chainedIdentifiers(from base: String, adding links: [String]) -> [String] {
        var chain = [base]
        for link in links { chain.append("\(chain[chain.count - 1])-\(link)") }
        return chain
    }

    @Test func `a spawn failure rolls the provisioned directory back completely`() throws {
        #expect(!FileManager.default.fileExists(atPath: canary))
        #expect(!FileManager.default.fileExists(atPath: stage.path("no-such-worker")))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "never delivered", "backend": "absent",
                          "workspace": "provisioned"]) },
        ], environment: try configured())

        let failure = try #require(replies[2])
        #expect(failure.isError)
        #expect(failure.text.hasPrefix("fault: "))
        #expect(failure.text.contains("the worker could not be started"),
                "the spawn remains the reported cause; rollback does not replace it")

        let recordDirectories = dispatchDirectories(under: records)
        #expect(recordDirectories.count == 1,
                "the pre-spawn record remains as evidence even though no worker existed")
        let id = try #require(recordDirectories.first).lastPathComponent
        #expect(!FileManager.default.fileExists(
            atPath: workspaces.appendingPathComponent(id, isDirectory: true).path),
            "the directory made for the worker that never spawned was rolled back")
        #expect(try directories(in: workspaces) == ["quarantine", "reclaiming"],
                "no provisioned directory remains in the live workspace namespace")
        #expect(try entries(in: workspaces.appendingPathComponent("quarantine")).isEmpty,
                "rollback leaves nothing stranded in quarantine")
        #expect(try entries(in: workspaces.appendingPathComponent("reclaiming")).isEmpty,
                "rollback completes deletion rather than leaving a reclaim in flight")
        #expect(!FileManager.default.fileExists(atPath: canary))
    }

    /// One observation taken from inside the conversation, carried out to the
    /// assertion — a fact about a moment cannot be re-read once the moment has
    /// gone.
    private final class Box<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private var held: Value?
        var value: Value? {
            get { lock.withLock { held } }
            set { lock.withLock { held = newValue } }
        }
    }

    /// A directory cowork provisioned and then could not OPEN is rolled back
    /// before the dispatch is refused.
    ///
    /// The two halves of provisioning fail independently, and this is the
    /// second one. `provision` mints the directory through descriptors it has
    /// held since startup; `FileSystemWorkspaces.resolve` then opens the same
    /// directory by NAME, because a grant that comes back holding a descriptor
    /// is what the worker is moved into. Between those two the directory
    /// EXISTS, so a resolution that throws is the one refusal in this dispatch
    /// that has already made something — and the only thing that takes it back
    /// is the rollback in that catch. The refusal happens with or without it;
    /// what changes is whether cowork's own root keeps a directory no record
    /// will ever account for, which is precisely the state the never-spawned
    /// startup pass below exists to clean up after.
    ///
    /// Made to fail by moving the root out from under its own name mid-session
    /// and leaving a link to an empty directory at it. Cowork holds the root as
    /// a descriptor and never looks the name up again, so provisioning is
    /// untouched and lands in the directory it has been using all along; the
    /// by-path `open` inside resolution is the one thing that follows the name,
    /// and it lands somewhere the directory is not. That is the shape of the
    /// whole class — a name that stops meaning what the descriptor means, by an
    /// ancestor moved, unmounted, or made unsearchable — staged as the one
    /// member of it a test can hold still. The records root is left alone, so
    /// nothing else cowork does in the window is disturbed.
    @Test func `a directory whose grant cannot be resolved is rolled back before the refusal`()
    throws {
        #expect(!FileManager.default.fileExists(atPath: canary))
        let environment = try configured()
        // Where the name is made to point: real, reachable, and holding none of
        // cowork's directories.
        let elsewhere = URL(fileURLWithPath: stage.path("nowhere-in-particular"),
                            isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        // Where the root itself is put while its name says otherwise.
        let asOpened = records.appendingPathComponent("workspaces-as-opened", isDirectory: true)

        let swapped = Box<Bool>()
        let replies = try converse([
            { _ in .initialize },
            // Reached only once the initialize RESULT has come back, so cowork
            // has already opened its workspace root and holds it.
            { [workspaces, elsewhere, asOpened] _ in
                swapped.value = ((try? FileManager.default.moveItem(at: workspaces,
                                                                    to: asOpened)) != nil)
                    && ((try? FileManager.default.createSymbolicLink(
                            at: workspaces, withDestinationURL: elsewhere)) != nil)
                return .initialized
            },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "never delivered", "backend": "absent",
                          "workspace": "provisioned"]) },
        ], environment: environment)

        // The name put back over the directory cowork has been using all along,
        // so what is read below is read where cowork left it. Cowork is already
        // gone by here.
        try? FileManager.default.removeItem(at: workspaces)
        try FileManager.default.moveItem(at: asOpened, to: workspaces)

        try #require(swapped.value == true, """
            the root was never moved out from under its name, so this test drove an ordinary \
            dispatch and asserts on a world it did not stage
            """)
        let failure = try #require(replies[2])
        #expect(failure.isError)
        try #require(failure.text.contains("unreachable"), """
            the dispatch did not fail at RESOLUTION — a refusal from anywhere else happened \
            before a directory existed, so there is nothing here for a rollback to undo: \
            \(failure.text)
            """)
        #expect(failure.text.contains("unusable workspace"),
                "the resolution failure remains the reported cause: \(failure.text)")

        let left = try directories(in: workspaces)
        #expect(left == ["quarantine", "reclaiming"], """
            a dispatch refused because cowork could not open the directory it had just made \
            left that directory standing in cowork's own root, with no record to account for \
            it: \(left)
            """)
        #expect(try entries(in: workspaces.appendingPathComponent("quarantine")).isEmpty,
                "the rollback leaves nothing stranded in quarantine")
        #expect(try entries(in: workspaces.appendingPathComponent("reclaiming")).isEmpty,
                "the rollback completes deletion rather than leaving a reclaim in flight")
        #expect(!FileManager.default.fileExists(atPath: canary))
    }

    @Test func `a stranded never-spawned tree is gone before cowork serves anything`() throws {
        // The CALL SITE, driven end to end: everything the unit suite proves
        // about the pass is worthless if the built binary never runs it, and
        // deleting that one line left every other test green.
        //
        // And its ORDERING, which is why the observation is taken
        // mid-conversation rather than after the exit. `everSpawned` is
        // written only once `posix_spawn` has returned, so a pass running
        // beside a dispatch this run is accepting can read a record caught
        // mid-launch as one whose worker never existed, and reclaim the tree
        // under a live worker — milliseconds wide, and exactly the class
        // ADR 027 clause 5 exists to prevent. Startup reconciliation is about
        // a PREVIOUS run's records and has no business overlapping the work
        // this one is taking on, so it completes before the transport serves.
        #expect(!FileManager.default.fileExists(atPath: canary))
        let environment = try configured()
        let store = try FileSystemDispatchRecords(root: records)
        let root = try WorkspaceRoot(at: workspaces)

        let id = DispatchID(value: "d_STARTUP_NEVER_SPAWNED")
        let workspace = try root.provision(for: id)
        _ = try store.write(DispatchRecord(
            id: id, backend: "absent", task: "work",
            workspace: ResolvedWorkspace(path: workspace.path.path,
                                         identity: workspace.identity),
            provisioned: true))
        // Launch authorised, spawn never registered: the crash window this
        // pass exists for.
        _ = try store.launching(id, owner: nil)

        let whenServing = Box<Bool>()
        _ = try converse([
            { _ in .initialize },
            // Reached only once the initialize RESULT has come back, so the
            // transport is serving by definition.
            { _ in
                whenServing.value = FileManager.default.fileExists(atPath: workspace.path.path)
                return .initialized
            },
            { _ in .request(id: 2, method: "tools/list") },
        ], environment: environment)

        #expect(whenServing.value == false, """
            the first answer a caller can get is already behind the pass — so no dispatch \
            this run accepts can be caught mid-launch by reconciliation of the last one's
            """)
        #expect(!FileManager.default.fileExists(atPath: canary))
    }

    @Test func `a stranded tree whose recorded identity disagrees is still there when cowork serves`() throws {
        // Same staging as the arm above — that one is the control proving this
        // sweep DOES delete when the identities agree. The one difference: the
        // dispatch record carries a FileIdentity that disagrees with the one
        // `provision` wrote (same device, an inode that is not this directory's).
        // `recordedIdentity == workspace.identity` in reclaim is the only thing
        // between those untrusted bytes and deleting a tree cowork did not create.
        #expect(!FileManager.default.fileExists(atPath: canary))
        let environment = try configured()
        let store = try FileSystemDispatchRecords(root: records)
        let root = try WorkspaceRoot(at: workspaces)

        let id = DispatchID(value: "d_STARTUP_DISAGREEING_IDENTITY")
        let workspace = try root.provision(for: id)
        let forged = FileIdentity(device: workspace.identity.device,
                                  inode: workspace.identity.inode &+ 1)
        try #require(forged.device == workspace.identity.device
                     && forged.inode != workspace.identity.inode, """
            the forged identity does not disagree on inode, so this arm stages nothing the \
            comparison can refuse
            """)
        try #require(FileManager.default.fileExists(atPath: workspace.path.path), """
            the directory was never staged, so a survival assertion would pass on an empty world
            """)
        _ = try store.write(DispatchRecord(
            id: id, backend: "absent", task: "work",
            workspace: ResolvedWorkspace(path: workspace.path.path,
                                         identity: forged),
            provisioned: true))
        // Launch authorised, spawn never registered: the crash window this
        // pass exists for.
        _ = try store.launching(id, owner: nil)

        let whenServing = Box<Bool>()
        _ = try converse([
            { _ in .initialize },
            { _ in
                whenServing.value = FileManager.default.fileExists(atPath: workspace.path.path)
                return .initialized
            },
            { _ in .request(id: 2, method: "tools/list") },
        ], environment: environment)

        #expect(whenServing.value == true, """
            a dispatch record whose identity disagrees with the provision record was treated as \
            licence to delete the directory that still stood at that path
            """)
        #expect(FileManager.default.fileExists(atPath: workspace.path.path), """
            and the directory is gone after the conversation too — the sweep deleted a tree \
            whose recorded identity was not its own
            """)
        #expect(!FileManager.default.fileExists(atPath: canary))
    }

    // MARK: Whose directory the record says it is

    /// Whose directory a dispatch was to run in, as the CALLER asked for it.
    ///
    /// An enum rather than three near-duplicate tests, because the fact under
    /// test is a DISCRIMINATION: a record that answered "cowork made it" to
    /// every dispatch would satisfy the provisioned arm alone, and a record that
    /// answered it to none would satisfy the other two alone.
    enum WhoseDirectory: String, CaseIterable, Sendable {
        /// Cowork mints the directory under its own root.
        case coworkProvisionedIt
        /// The caller names a directory of their own, outside cowork's root.
        case theCallerGrantedOne
        /// No directory action at all.
        case nobodyAskedForOne

        /// The one fact the durable record must carry about it. It is what
        /// entitles a LATER cowork to remove the directory, so a record that
        /// says it about a caller's own directory is a licence to delete
        /// somebody else's tree.
        var coworkMadeIt: Bool { self == .coworkProvisionedIt }
    }

    /// What this arm sends as the dispatch's `workspace` argument. A function
    /// rather than a property on the enum: the granted arm names a directory
    /// belonging to THIS stage, and the arguments of a parameterised test are
    /// evaluated with no `self` to ask.
    private func requested(_ arm: WhoseDirectory, granting granted: URL) -> Any {
        switch arm {
        case .coworkProvisionedIt: return "provisioned"
        case .theCallerGrantedOne: return granted.path
        case .nobodyAskedForOne: return NSNull()
        }
    }

    /// The record cowork writes says truthfully whether cowork made the
    /// directory — read back off the store, which is the layer the rule lives in.
    ///
    /// Nothing downstream can recover this fact later: a caller grant and a
    /// provisioned directory arrive at the record in the same shape, and only
    /// this flag tells them apart. Crash recovery reads it and rolls a stranded
    /// tree back on the strength of it, so a build that writes `false` to
    /// everything quietly disables that recovery, and a build that writes `true`
    /// to everything hands a caller's own directory to a reclaim.
    ///
    /// Driven through the served tool with a backend whose executable is absent:
    /// the record is written BEFORE the spawn, so the failure leaves exactly the
    /// evidence this arm came to read.
    @Test(arguments: WhoseDirectory.allCases)
    func `the durable record says whether cowork made the directory`(
        _ arm: WhoseDirectory
    ) throws {
        #expect(!FileManager.default.fileExists(atPath: canary))
        let granted = URL(fileURLWithPath: stage.path("granted-by-the-caller"), isDirectory: true)
        try FileManager.default.createDirectory(at: granted, withIntermediateDirectories: true)

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { [self] _ in .call(id: 2, "dispatch_start",
                                ["intent": "a journey dispatch", "task": "never delivered", "backend": "absent",
                                 "workspace": requested(arm, granting: granted)]) },
        ], environment: try configured())

        let failure = try #require(replies[2])
        try #require(failure.isError, """
            the absent worker did not fail the dispatch for \(arm.rawValue), so there is no \
            pre-spawn record to read: \(failure.text)
            """)
        let minted = dispatchDirectories(under: records)
        try #require(minted.count == 1, "one pre-spawn record survives for \(arm.rawValue)")
        let id = try #require(minted.first).lastPathComponent

        let store = try FileSystemDispatchRecords(openingExistingRoot: records)
        let written = try #require(try store.record(DispatchID(value: id)))
        #expect(written.provisioned == arm.coworkMadeIt, """
            the record says cowork made the directory: \(written.provisioned), for a dispatch \
            where \(arm.rawValue)
            """)
        // And the arm really is the branch it claims to be, so the flag above is
        // being read about the case it names.
        switch arm {
        case .coworkProvisionedIt:
            #expect(written.workspace?.path.hasSuffix("/workspaces/\(id)") == true, """
                the record's directory is not the one cowork mints for this id: \
                \(written.workspace?.path ?? "none")
                """)
        case .theCallerGrantedOne:
            #expect(written.workspace.map { real($0.path) } == real(granted.path), """
                the record's directory is not the one the caller granted: \
                \(written.workspace?.path ?? "none")
                """)
        case .nobodyAskedForOne:
            #expect(written.workspace == nil, """
                a dispatch that asked for no directory was recorded with one: \
                \(written.workspace?.path ?? "none")
                """)
        }
        #expect(!FileManager.default.fileExists(atPath: canary))
    }

    /// The flag's CONSEQUENCE, from a record the real Dispatcher wrote.
    ///
    /// The arm above pins what the record says; this pins that the saying is
    /// worth something. A dispatch-time rollback that fails leaves the directory
    /// at the root exactly as a crash between provisioning and the spawn does,
    /// and the next cowork must roll it back — which it may only do because that
    /// dispatch's own record says cowork made the directory.
    ///
    /// The rollback is made to fail by taking write permission off `quarantine`
    /// for the length of the dispatch: reclaim DETACHES by renaming into it, and
    /// a rename refused for a reason that is not a mount boundary is a refusal
    /// that leaves the directory where it stands. The mode is restored before
    /// the second cowork starts, so the pass under test meets an ordinary root.
    @Test func `a directory the dispatcher recorded as cowork's own is rolled back next start`()
    throws {
        #expect(!FileManager.default.fileExists(atPath: canary))
        let environment = try configured()
        _ = try WorkspaceRoot(at: workspaces)
        let quarantine = workspaces.appendingPathComponent("quarantine", isDirectory: true)
        let reclaiming = workspaces.appendingPathComponent("reclaiming", isDirectory: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500],
                                              ofItemAtPath: quarantine.path)

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "never delivered", "backend": "absent",
                          "workspace": "provisioned"]) },
        ], environment: environment)

        let failure = try #require(replies[2])
        try #require(failure.isError, "the absent worker failed the dispatch: \(failure.text)")
        let minted = dispatchDirectories(under: records)
        try #require(minted.count == 1, "the pre-spawn record survives the failed spawn")
        let id = try #require(minted.first).lastPathComponent
        let stranded = workspaces.appendingPathComponent(id, isDirectory: true)
        // The staging's own control. Without it a rollback that worked would
        // leave nothing to find and every assertion below would pass on an
        // empty world.
        try #require(FileManager.default.fileExists(atPath: stranded.path), """
            nothing was stranded: dispatch-time rollback removed the directory anyway, so this \
            arm is not exercising the startup pass at all
            """)
        try FileManager.default.setAttributes([.posixPermissions: 0o700],
                                              ofItemAtPath: quarantine.path)

        let outcome = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .request(id: 2, method: "tools/list") },
        ], environment: environment)

        #expect(outcome.exitStatus == 0, "the second cowork serves, sweeps, and exits cleanly")
        #expect(!FileManager.default.fileExists(atPath: stranded.path), """
            a directory the DISPATCHER recorded as cowork's own, stranded by a rollback that \
            could not detach it, survived the next cowork's startup pass
            """)
        #expect(try entries(in: quarantine).isEmpty,
                "the startup rollback completes rather than leaving the tree detached")
        #expect(try entries(in: reclaiming).isEmpty,
                "the startup rollback completes rather than leaving a reclaim in flight")
        #expect(!FileManager.default.fileExists(atPath: canary))
    }

    // MARK: What the never-spawned pass will and will not roll back

    /// What is sitting at the path a never-spawned record names, by the time a
    /// later cowork comes to look.
    enum WhatOccupiesTheRecordedPath: String, CaseIterable, Sendable {
        /// The directory cowork provisioned, still itself. The positive control:
        /// without it, "roll nothing back, ever" satisfies every other arm.
        case theDirectoryCoworkProvisioned
        /// A regular file under that name. The rule's own case.
        case aRegularFile
        /// Nothing at all — a rollback that already happened.
        case nothingAtAll
        /// A symbolic link that resolves to a directory somewhere else.
        case aSymbolicLinkToADirectory

        /// What the pass must RETURN for this arm.
        ///
        /// The outcome list is where this rule is observable at all: the
        /// composition root discards it, so nothing further downstream can see
        /// the difference between rolling a file back and declining to.
        var expected: [Reclamation] {
            switch self {
            case .theDirectoryCoworkProvisioned: [.removed]
            case .aRegularFile, .nothingAtAll: []
            // Detached by name, found not to be a directory once detached, and
            // put straight back. Pinned as measured rather than as designed.
            case .aSymbolicLinkToADirectory: [.mismatch(repaired: true)]
            }
        }
    }

    /// Crash recovery rolls back a stranded DIRECTORY and never a file that
    /// happens to occupy the recorded name.
    ///
    /// Asserted on what `sweepNeverSpawned` RETURNS, because that is the only
    /// place the rule shows. A file taken through the rollback is detached into
    /// `quarantine/`, found not to be a directory, and renamed back byte for
    /// byte — so the filesystem afterwards is identical either way, and the
    /// composition root throws the outcome list away. The suite drives the built
    /// binary everywhere it can; here the built binary is structurally blind to
    /// the difference, and the runner in this process is the layer that is not.
    @Test(arguments: WhatOccupiesTheRecordedPath.allCases)
    func `the never-spawned pass rolls back a directory and never a file`(
        _ arm: WhatOccupiesTheRecordedPath
    ) throws {
        #expect(!FileManager.default.fileExists(atPath: canary))
        let store = try FileSystemDispatchRecords(root: records)
        let root = try WorkspaceRoot(at: workspaces)
        let runner = TeardownRunner(control: RealProcessControl(), root: root)
        let quarantine = workspaces.appendingPathComponent("quarantine", isDirectory: true)
        let reclaiming = workspaces.appendingPathComponent("reclaiming", isDirectory: true)

        let id = DispatchID(value: "d_C12_NEVER_SPAWNED")
        let provisioned = try root.provision(for: id)
        let recorded = provisioned.path
        let contents = "a file no rollback may take"
        let target = URL(fileURLWithPath: stage.path("where-the-link-points"), isDirectory: true)
        switch arm {
        case .theDirectoryCoworkProvisioned:
            try "the tree a crash stranded".write(
                to: recorded.appendingPathComponent("keepsake"),
                atomically: true, encoding: .utf8)
        case .aRegularFile:
            try FileManager.default.removeItem(at: recorded)
            try contents.write(to: recorded, atomically: true, encoding: .utf8)
        case .nothingAtAll:
            try FileManager.default.removeItem(at: recorded)
        case .aSymbolicLinkToADirectory:
            try FileManager.default.removeItem(at: recorded)
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            try contents.write(to: target.appendingPathComponent("keepsake"),
                               atomically: true, encoding: .utf8)
            try FileManager.default.createSymbolicLink(at: recorded, withDestinationURL: target)
        }
        // Provisioned and launch-authorised, spawn never registered: the crash
        // window the pass exists for, and the only shape it acts on.
        _ = try store.write(DispatchRecord(
            id: id, backend: "absent", task: "work",
            workspace: ResolvedWorkspace(path: recorded.path, identity: provisioned.identity),
            provisioned: true))
        _ = try store.launching(id, owner: nil)

        let outcomes = runner.sweepNeverSpawned(records: store)

        #expect(outcomes == arm.expected, """
            the never-spawned pass came to \(outcomes) about a recorded path holding \
            \(arm.rawValue)
            """)
        switch arm {
        case .theDirectoryCoworkProvisioned:
            #expect(!FileManager.default.fileExists(atPath: recorded.path),
                    "the stranded directory was rolled back")
        case .aRegularFile:
            #expect((try? String(contentsOf: recorded, encoding: .utf8)) == contents, """
                a regular file at the recorded path did not survive the pass unchanged
                """)
        case .nothingAtAll:
            #expect(!FileManager.default.fileExists(atPath: recorded.path))
        case .aSymbolicLinkToADirectory:
            #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: recorded.path))
                    == target.path, "the link itself is left where it was")
            #expect((try? String(contentsOf: target.appendingPathComponent("keepsake"),
                                 encoding: .utf8)) == contents, """
                the pass followed a symbolic link out of cowork's root and reclaimed what it \
                pointed at
                """)
        }
        #expect(try entries(in: quarantine).isEmpty,
                "the pass leaves nothing detached in quarantine for \(arm.rawValue)")
        #expect(try entries(in: reclaiming).isEmpty,
                "the pass leaves no reclaim in flight for \(arm.rawValue)")
        #expect(!FileManager.default.fileExists(atPath: canary))
    }

//: @use-case:dispatch.workspace.a_crash_mid_reclaim_is_finished_on_the_next_start
    @Test func `startup sweeps only workspace trees its durable records justify`() throws {
        #expect(!FileManager.default.fileExists(atPath: canary))
        let environment = try configured()
        let root = try WorkspaceRoot(at: workspaces)
        let quarantine = workspaces.appendingPathComponent("quarantine", isDirectory: true)
        let reclaiming = workspaces.appendingPathComponent("reclaiming", isDirectory: true)

        let matching = try root.provision(for: DispatchID(value: "d_STARTUP_MATCH"))
        let matchingStranded = quarantine
            .appendingPathComponent("\(matching.id.value)-crash", isDirectory: true)
        try "remove only this recorded tree".write(
            to: matching.path.appendingPathComponent("canary"),
            atomically: true, encoding: .utf8)
        try FileManager.default.moveItem(at: matching.path, to: matchingStranded)

        let mismatching = try root.provision(for: DispatchID(value: "d_STARTUP_MISMATCH"))
        let createdTree = URL(fileURLWithPath: stage.path("recorded-created-tree"),
                              isDirectory: true)
        try FileManager.default.moveItem(at: mismatching.path, to: createdTree)
        try FileManager.default.createDirectory(at: mismatching.path,
                                                withIntermediateDirectories: false)
        let strangerCanary = mismatching.path.appendingPathComponent("canary")
        try "keep the stranger".write(to: strangerCanary, atomically: true, encoding: .utf8)
        let mismatchingStranded = quarantine
            .appendingPathComponent("\(mismatching.id.value)-crash", isDirectory: true)
        try FileManager.default.moveItem(at: mismatching.path, to: mismatchingStranded)

        let unrecorded = reclaiming.appendingPathComponent("unrecorded", isDirectory: true)
        try FileManager.default.createDirectory(at: unrecorded,
                                                withIntermediateDirectories: false)
        let unrecordedCanary = unrecorded.appendingPathComponent("canary")
        try "keep the unrecorded tree".write(to: unrecordedCanary,
                                             atomically: true, encoding: .utf8)

        let undetached = try root.provision(for: DispatchID(value: "d_STARTUP_UNDETACHED"))

        let outcome = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .request(id: 2, method: "tools/list") },
        ], environment: environment)

        #expect(outcome.exitStatus == 0, "cowork serves, sweeps, and exits cleanly")
        #expect(!FileManager.default.fileExists(atPath: matchingStranded.path),
                "the matching quarantine identity is condemned and removed at startup")
        #expect(!FileManager.default.fileExists(atPath: mismatchingStranded.path))
        #expect(try String(contentsOf: strangerCanary, encoding: .utf8) == "keep the stranger",
                "the mismatching quarantine identity is repaired, never deleted")
        #expect(FileManager.default.fileExists(atPath: createdTree.path),
                "the recorded creation identity survives beside the repaired stranger")
        #expect(try String(contentsOf: unrecordedCanary, encoding: .utf8)
                == "keep the unrecorded tree",
                "membership in reclaiming is not authority to delete")
        #expect(FileManager.default.fileExists(atPath: undetached.path.path),
                "a live name that was never detached stays on the safe side of the sweep")
        #expect(!FileManager.default.fileExists(atPath: canary))
    }

    /// How a condemnation record names the tree it was written for.
    ///
    /// The record is FOUND by a filename keyed to the detached entry, and then
    /// checked against the `leaf` written inside it. Only the second is a
    /// statement the record makes, and an arm set that stages nothing but a
    /// MISSING record never reaches it: the sweep refuses on "no record at all",
    /// and a build that never compares the name behaves identically.
    enum CondemnationNaming: String, CaseIterable, Sendable {
        /// The value itself, and the arm that stops the rule being "refuse
        /// everything": a record naming this exact tree must authorise its
        /// removal.
        case namesTheTreeExactly
        /// One below the value: the same length, one character different.
        case namesItOffByOneCharacter
        /// One below it the other way: a proper prefix of the entry's name.
        case namesAProperPrefixOfIt
        /// No record beside the tree at all.
        case namesNothingAtAll

        var authorisesRemoval: Bool { self == .namesTheTreeExactly }
    }

    /// The `leaf` this arm writes into the condemnation record, or `nil` for the
    /// arm that writes no record.
    private func condemnationLeaf(_ arm: CondemnationNaming, of entry: String) -> String? {
        switch arm {
        case .namesTheTreeExactly: return entry
        case .namesItOffByOneCharacter: return String(entry.dropLast()) + "z"
        case .namesAProperPrefixOfIt: return String(entry.dropLast(2))
        case .namesNothingAtAll: return nil
        }
    }

    /// A tree under `reclaiming/` is deleted only where its own condemnation
    /// record names THAT tree.
    ///
    /// Membership in `reclaiming/` is not authority, and neither is a record
    /// that happens to sit beside the tree: the identity in these records is the
    /// tree's real one, so an arm that mis-names the leaf is wrong about nothing
    /// else. A sweep that stopped comparing the name would delete three of these
    /// four trees, and the difference is on the filesystem after a real start.
    @Test(arguments: CondemnationNaming.allCases)
    func `a condemned tree is removed only where its record names that tree`(
        _ arm: CondemnationNaming
    ) throws {
        #expect(!FileManager.default.fileExists(atPath: canary))
        let environment = try configured()
        _ = try WorkspaceRoot(at: workspaces)
        let reclaiming = workspaces.appendingPathComponent("reclaiming", isDirectory: true)
        let entry = "d_C05_STRANDED-detached"
        let tree = reclaiming.appendingPathComponent(entry, isDirectory: true)
        try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: false)
        let keepsake = tree.appendingPathComponent("keepsake")
        let kept = "only a record naming this tree may remove it"
        try kept.write(to: keepsake, atomically: true, encoding: .utf8)
        if let leaf = condemnationLeaf(arm, of: entry) {
            try condemn(entry, naming: leaf, identifying: tree)
        }

        let outcome = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .request(id: 2, method: "tools/list") },
        ], environment: environment)

        #expect(outcome.exitStatus == 0, "cowork serves, sweeps, and exits cleanly")
        if arm.authorisesRemoval {
            #expect(!FileManager.default.fileExists(atPath: tree.path), """
                a condemnation record naming this exact tree did not authorise its removal, so \
                the rule below is satisfied by refusing everything
                """)
            #expect(try entries(in: reclaiming).isEmpty,
                    "the authorised removal finishes rather than leaving the tree half gone")
        } else {
            #expect((try? String(contentsOf: keepsake, encoding: .utf8)) == kept, """
                the sweep removed a tree whose condemnation record \(arm.rawValue) rather than \
                naming it
                """)
        }
        #expect(!FileManager.default.fileExists(atPath: canary))
    }

    /// A tree stranded in `quarantine/` is judged against the provision record
    /// it was created under, never against a neighbour that shares its prefix.
    ///
    /// The candidate filter is "the detached name begins with `<id>-`", so in a
    /// dash-delimited chain every ancestor matches and only the longest is the
    /// tree's own. Each vacated root name is re-occupied here, so a sweep that
    /// judged a tree against a neighbour finds the name it wants to put the tree
    /// back under already taken, cannot repair, and leaves the tree in
    /// quarantine where the assertion can see it.
    ///
    /// DELIBERATELY PROBABILISTIC, and it cannot be otherwise: a build that took
    /// the first matching record instead of the longest takes whatever `readdir`
    /// yields first, and that order is not this test's to choose. Two
    /// differently-named chains of five are staged rather than one, so the wrong
    /// build survives only if BOTH chains come back in exactly reverse order.
    @Test func `a stranded tree is judged against its own record, not a prefix-sharing one`()
    throws {
        #expect(!FileManager.default.fileExists(atPath: canary))
        let environment = try configured()
        let root = try WorkspaceRoot(at: workspaces)
        let quarantine = workspaces.appendingPathComponent("quarantine", isDirectory: true)
        let reclaiming = workspaces.appendingPathComponent("reclaiming", isDirectory: true)
        let live = "a live name, never a stranded tree's to take"

        var identifiers: [String] = []
        for chain in [chainedIdentifiers(from: "d_C07alpha", adding: ["b", "c", "d", "e"]),
                      chainedIdentifiers(from: "d_C07zulu", adding: ["m", "n", "o", "p"])] {
            for id in chain {
                let provisioned = try root.provision(for: DispatchID(value: id))
                try "the tree provisioned as \(id)".write(
                    to: provisioned.path.appendingPathComponent("keepsake"),
                    atomically: true, encoding: .utf8)
                try FileManager.default.moveItem(
                    at: provisioned.path,
                    to: quarantine.appendingPathComponent("\(id)-crash", isDirectory: true))
                let occupied = workspaces.appendingPathComponent(id, isDirectory: true)
                try FileManager.default.createDirectory(at: occupied,
                                                        withIntermediateDirectories: false)
                try live.write(to: occupied.appendingPathComponent("keepsake"),
                               atomically: true, encoding: .utf8)
                identifiers.append(id)
            }
        }

        let outcome = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .request(id: 2, method: "tools/list") },
        ], environment: environment)

        #expect(outcome.exitStatus == 0, "cowork serves, sweeps, and exits cleanly")
        #expect(try entries(in: quarantine).isEmpty, """
            a stranded tree was judged against a prefix-sharing neighbour's record, so the sweep \
            tried to put it back under a name that was taken and left it stranded
            """)
        #expect(try entries(in: reclaiming).isEmpty,
                "each stranded tree is condemned and finished, not left mid-reclaim")
        #expect(try directories(in: workspaces)
                == (identifiers + ["quarantine", "reclaiming"]).sorted(), """
                the sweep put a stranded tree back at the root under a name that was not its own
                """)
        for id in identifiers {
            #expect((try? String(contentsOf: workspaces.appendingPathComponent(id)
                                     .appendingPathComponent("keepsake"), encoding: .utf8))
                    == live, "the live directory named \(id) was disturbed by the sweep")
        }
        #expect(!FileManager.default.fileExists(atPath: canary))
    }

    /// WHICH directory a condemnation record identifies.
    ///
    /// A condemnation record makes two statements and they are independent: the
    /// `leaf` says which entry this authority is about, and the identity says
    /// which directory that entry must BE. The arms above vary the leaf and
    /// carry the tree's true identity throughout, so nothing there decides
    /// whether the identity is consulted at all — these are that value's other
    /// neighbours.
    enum TheIdentityACondemnationRecordCarries: String, CaseIterable, Sendable {
        /// The condemned tree's own. The record a real reclaim writes, and the
        /// arm that stops the rule collapsing into "refuse everything".
        case theCondemnedTreesOwn
        /// A different directory's, taken off a real one on the SAME volume so
        /// the wrong arm is wrong about the inode and about nothing else. What
        /// a record says once the tree it was written about has been replaced
        /// under that name.
        case aDifferentDirectorysOnTheSameVolume

        var authorisesRemoval: Bool { self == .theCondemnedTreesOwn }
    }

    /// The last gate before a recursive delete re-checks WHICH directory it is
    /// holding, not merely that one is there.
    ///
    /// Everything upstream of it decides by NAME — the leaf comparison, and
    /// membership of `reclaiming/` itself — and a name is the one thing another
    /// party can move something else under. So this is the only statement in
    /// the protocol that ties the authority to a directory rather than to a
    /// string, and it is the statement immediately before a whole tree goes. A
    /// build that asked only whether SOMETHING was there would delete whatever
    /// now stands at the name on the strength of a record about something else.
    ///
    /// Driven through the built binary's startup sweep, like the leaf arms
    /// above: that sweep is the only caller in the shipped product that reaches
    /// the gate with an identity read off disk rather than one measured moments
    /// earlier, so it is the only place a record's identity can honestly
    /// disagree with the tree it names.
    @Test(arguments: TheIdentityACondemnationRecordCarries.allCases)
    func `a condemned tree is removed only where its record identifies that tree`(
        _ arm: TheIdentityACondemnationRecordCarries
    ) throws {
        #expect(!FileManager.default.fileExists(atPath: canary))
        let environment = try configured()
        _ = try WorkspaceRoot(at: workspaces)
        let reclaiming = workspaces.appendingPathComponent("reclaiming", isDirectory: true)
        let entry = "d_C07_STRANDED-detached"
        let tree = reclaiming.appendingPathComponent(entry, isDirectory: true)
        try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: false)
        let keepsake = tree.appendingPathComponent("keepsake")
        let kept = "only a record identifying this tree may remove it"
        try kept.write(to: keepsake, atomically: true, encoding: .utf8)

        // Somewhere real to take a foreign identity from, rather than an
        // invented one, so the record stages an identity a filesystem could
        // actually have issued.
        let elsewhere = URL(fileURLWithPath: stage.path("another-directory-entirely"),
                            isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let foreign = try identity(of: elsewhere)
        let own = try identity(of: tree)
        try #require(foreign.device == own.device, """
            the foreign identity is on another volume, so a refusal below would be the mount \
            boundary's rather than this gate's
            """)
        try #require(foreign.inode != own.inode, """
            the foreign identity IS this tree's, so the wrong arm stages nothing wrong at all
            """)

        // The leaf names the tree exactly in BOTH arms, so the gate that
        // compares names cannot be what decides either of them.
        try condemn(entry, naming: entry,
                    identifying: arm.authorisesRemoval ? tree : elsewhere)

        let outcome = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .request(id: 2, method: "tools/list") },
        ], environment: environment)

        #expect(outcome.exitStatus == 0, "cowork serves, sweeps, and exits cleanly")
        if arm.authorisesRemoval {
            #expect(!FileManager.default.fileExists(atPath: tree.path), """
                a condemnation record carrying this tree's own identity did not authorise its \
                removal, so the refusal below is satisfied by a sweep that deletes nothing
                """)
            #expect(try entries(in: reclaiming).isEmpty,
                    "the authorised removal finishes rather than leaving the tree half gone")
        } else {
            #expect((try? String(contentsOf: keepsake, encoding: .utf8)) == kept, """
                the sweep deleted a tree recursively on the authority of a condemnation record \
                that identifies a different directory entirely
                """)
            #expect(try entries(in: reclaiming) == [entry], """
                the tree a record could not identify was moved on anyway rather than left where \
                it stood
                """)
        }
        #expect(FileManager.default.fileExists(atPath: elsewhere.path), """
            the sweep followed a borrowed identity to the directory it was taken from
            """)
        #expect(!FileManager.default.fileExists(atPath: canary))
    }
//: @use-case:end dispatch.workspace.a_crash_mid_reclaim_is_finished_on_the_next_start
}
