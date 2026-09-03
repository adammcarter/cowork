import CoworkKit
import Darwin
import Foundation
import Testing

/// The journey for
/// `dispatch.workspace.cowork_chooses_the_location_and_a_caller_named_path_is_refused`.
///
/// Provisioning deliberately gives the caller no pathname input: cowork mints
/// the dispatch, makes one directory under its own records root, records that
/// fact, and only then tells the caller where the worker ran. The refusal and
/// the successful run both go through the built server so the evidence covers
/// the served argument, record minting, filesystem, spawn, and rendered reply.
@Suite
struct CoworkChoosesTheProvisionedLocationJourney {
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
        [cli.location]
        executable = "/bin/pwd"
        args = []
        task_delivery = "stdin_raw"
        verdict = "exit_code"

        [provider.omlx]
        base_url = "http://127.0.0.1:1"
        kind = "openai_compatible"

        """)
    }

    private func directories(in directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isDirectoryKey]
        ).filter {
            try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        }.map(\.lastPathComponent).sorted()
    }

    private func entries(in directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
    }

    private func real(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    /// What cowork says when a caller's grant resolves to a place cowork owns.
    ///
    /// Written out whole, and naming the path the CALLER spelled rather than the
    /// one cowork resolved: a refusal that echoed the canonical form would leave
    /// a caller who typed a symlink unable to find the string they are being
    /// told about.
    private func grantIsUnderCoworkRoot(naming path: String) -> String {
        """
        refused: dispatch.workspace_under_cowork_root: \(path) resolves inside cowork's own \
        workspace root, which cowork provisions and reclaims. A caller grant in there is either \
        a collision with a name cowork owns or a directory a reclaim may remove; grant a \
        directory outside cowork's root, or dispatch with workspace "provisioned" and let cowork \
        make one. Nothing was started.
        """
    }

    /// What cowork says when a model dispatch is handed any directory at all.
    private let endpointStartsNoWorker = """
        refused: a workspace is the directory a WORKER is started in, and omlx/qwen starts \
        none: a model dispatch is one request to a configured host. Dispatch it with a null \
        workspace, which is what applying no directory action already means.
        """

    /// One spelling of a directory cowork owns, as a caller would have to type
    /// it. An enum rather than a list of paths because a parameterised test's
    /// arguments are evaluated with no `self` to ask, and every one of these is
    /// a fact about THIS stage's records root.
    enum GrantCoworkOwns: String, CaseIterable, Sendable {
        /// The boundary itself. Cowork provisions inside this directory and
        /// reclaims inside it, so a caller who is handed it is handed the root
        /// of everything cowork deletes.
        case theWorkspaceRootItself
        /// One below the boundary, in the two names the reclaim protocol owns.
        case theQuarantineNamespace
        case theReclaimingNamespace
        /// One below the boundary, in a leaf cowork could mint for a dispatch.
        case aLeafCoworkCouldMint
        /// The boundary again, reached by a name the caller made. Cowork's
        /// comparison resolves symlinks on both sides, so this is the root
        /// however it is spelled.
        case theRootThroughASymlink
        /// The boundary again, spelled with a dot segment that standardisation
        /// removes.
        case theRootThroughADotDotSegment
    }

    /// The path for one arm, plus whatever that arm has to put on disk first.
    private func grant(for arm: GrantCoworkOwns) throws -> String {
        switch arm {
        case .theWorkspaceRootItself:
            return workspaces.path
        case .theQuarantineNamespace:
            return workspaces.appendingPathComponent("quarantine", isDirectory: true).path
        case .theReclaimingNamespace:
            return workspaces.appendingPathComponent("reclaiming", isDirectory: true).path
        case .aLeafCoworkCouldMint:
            return workspaces.appendingPathComponent("d_one-cowork-could-mint",
                                                     isDirectory: true).path
        case .theRootThroughASymlink:
            // Dangling when it is made and whole by the time cowork reads it:
            // the root itself is created by the server at startup.
            let link = URL(fileURLWithPath: stage.path("another-name-for-coworks-root"))
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: workspaces)
            return link.path
        case .theRootThroughADotDotSegment:
            return workspaces.path + "/../workspaces"
        }
    }

//: @use-case:dispatch.workspace.cowork_chooses_the_location_and_a_caller_named_path_is_refused
    @Test func `a non-absolute string cannot name a workspace`() throws {
        #expect(!FileManager.default.fileExists(atPath: canary))
        let relative = "caller-named-\(UUID().uuidString)"

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "work", "backend": "location",
                          "workspace": relative]) },
        ], environment: try configured())

        let refusal = try #require(replies[2])
        #expect(refusal.isError)
        #expect(refusal.text == """
            refused: dispatch_start needs workspace as null, "provisioned", or an absolute path \
            beginning with "/"; relative and "~" paths are not expanded
            """)
        #expect(dispatchDirectories(under: records).isEmpty,
                "the refusal happens before an identifier or record is minted")
        #expect(try entries(in: workspaces) == ["quarantine", "reclaiming"],
                "only the workspace protocol's own empty bookkeeping directories exist")
        #expect(!FileManager.default.fileExists(atPath: canary))
    }

    /// The fence around cowork's OWN root, exercised at the value and one below
    /// it — including the root itself, which is the arm the class was missing.
    ///
    /// A caller handed the root is handed the directory cowork provisions inside
    /// and reclaims inside, so an admitted grant there is a caller working in a
    /// tree cowork may one day remove out from under them. The refusal is
    /// asserted through the served tool rather than against the dispatcher,
    /// because "nothing was started" is a claim about the whole path from the
    /// argument to the filesystem.
    @Test(arguments: GrantCoworkOwns.allCases)
    func `a caller grant that resolves inside cowork's own root is refused whole`(
        _ arm: GrantCoworkOwns
    ) throws {
        #expect(!FileManager.default.fileExists(atPath: canary))
        let named = try grant(for: arm)

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "work", "backend": "location",
                          "workspace": named]) },
        ], environment: try configured())

        let refusal = try #require(replies[2])
        #expect(refusal.isError, """
            a grant inside cowork's own workspace root was admitted for \(arm.rawValue): \
            \(refusal.text)
            """)
        #expect(refusal.text == grantIsUnderCoworkRoot(naming: named), """
            the refusal is not the one this fence exists to give for \(arm.rawValue): \
            \(refusal.text)
            """)
        #expect(dispatchDirectories(under: records).isEmpty,
                "the refusal happens before an identifier or record is minted")
        #expect(try entries(in: workspaces) == ["quarantine", "reclaiming"],
                "nothing was created inside the root the caller tried to name")
        #expect(!FileManager.default.fileExists(atPath: canary))
    }

    /// The near miss, and it must be ADMITTED.
    ///
    /// `workspaces-sibling` is the root's own path with a suffix and no
    /// separator, so a fence written as "begins with the root" swallows it. The
    /// worker runs and reports its own directory, which is what makes this an
    /// admission rather than the absence of a refusal.
    @Test func `a directory whose name merely begins with cowork's root is admitted`() throws {
        #expect(!FileManager.default.fileExists(atPath: canary))
        let sibling = records.appendingPathComponent("workspaces-sibling", isDirectory: true)
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "report the granted location", "backend": "location",
                          "workspace": sibling.path]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: try configured())

        let accepted = try #require(replies[2])
        #expect(!accepted.isError, """
            a directory OUTSIDE cowork's root was refused because its name starts with the \
            root's: \(accepted.text)
            """)
        let ending = try #require(replies[3])
        #expect(!ending.isError)
        let record = ending.text
        #expect(record.contains("state: succeeded"),
                "the worker ran in the directory the caller granted: \(record)")
        #expect(record.contains("workspace: \(real(sibling.path))"),
                "the record names the directory the caller granted: \(record)")
        let workerPath = spokenOnStdout(record).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(real(workerPath) == real(sibling.path),
                "the worker's own pwd is the granted directory, not one cowork chose")
        #expect(try entries(in: workspaces) == ["quarantine", "reclaiming"],
                "a granted directory provisions nothing inside cowork's root")
        #expect(!FileManager.default.fileExists(atPath: canary))
    }
//: @use-case:end dispatch.workspace.cowork_chooses_the_location_and_a_caller_named_path_is_refused

//: @use-case:dispatch.workspace.an_endpoint_refuses_provisioning_before_anything_is_created
    @Test func `an endpoint refuses a directory because it starts no local worker`() throws {
        #expect(!FileManager.default.fileExists(atPath: canary))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "work", "backend": "omlx/qwen",
                          "workspace": "provisioned"]) },
        ], environment: try configured())

        let refusal = try #require(replies[2])
        #expect(refusal.isError)
        #expect(refusal.text.hasPrefix("refused: "))
        #expect(refusal.text.contains("starts none"),
                "the refusal says an endpoint starts no local worker")
        #expect(refusal.text.contains("null workspace"),
                "the refusal names the supported no-directory request")
        #expect(dispatchDirectories(under: records).isEmpty,
                "the endpoint refusal happens before an identifier or record is minted")
        #expect(try entries(in: workspaces) == ["quarantine", "reclaiming"],
                "the endpoint refusal creates no provisioned directory")
        #expect(!FileManager.default.fileExists(atPath: canary))
    }

    /// The other two branches of the workspace union against the same endpoint.
    ///
    /// `provisioned` is above; this is the caller-granted path, which is the
    /// branch the gate's own wording ("a workspace is the directory a WORKER is
    /// started in") refuses for exactly the same reason and which nothing was
    /// asking for. An endpoint that accepted it would record `workspace: null`
    /// and the caller's directory would be dropped in silence.
    @Test func `an endpoint refuses a caller-granted directory by the same name`() throws {
        #expect(!FileManager.default.fileExists(atPath: canary))
        let granted = URL(fileURLWithPath: stage.path("a-directory-a-worker-could-have-used"))
        try FileManager.default.createDirectory(at: granted, withIntermediateDirectories: true)

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "work", "backend": "omlx/qwen",
                          "workspace": granted.path]) },
        ], environment: try configured())

        let refusal = try #require(replies[2])
        #expect(refusal.isError,
                "an endpoint accepted a directory it can do nothing with: \(refusal.text)")
        #expect(refusal.text == endpointStartsNoWorker, """
            a granted directory is refused by a DIFFERENT name from `provisioned`, or not by \
            this gate at all: \(refusal.text)
            """)
        #expect(dispatchDirectories(under: records).isEmpty,
                "the endpoint refusal happens before an identifier or record is minted")
        #expect(try entries(in: workspaces) == ["quarantine", "reclaiming"],
                "the endpoint refusal creates no provisioned directory")
        #expect(try entries(in: granted).isEmpty,
                "nothing was put in the directory the caller named")
        #expect(!FileManager.default.fileExists(atPath: canary))
    }

    /// The control, and it is what stops the two arms above being satisfied by a
    /// build that refuses everything.
    ///
    /// A null workspace is the one branch of the union a model dispatch can
    /// honour, so it must pass this gate — and this endpoint points at a port
    /// nothing serves, so what it goes on to do is fail on the wire. Both facts
    /// are asserted: the gate did not fire, and the dispatch got far enough to
    /// be recorded and to end for a reason that is about the endpoint.
    @Test func `an endpoint dispatch with a null workspace passes this gate`() throws {
        #expect(!FileManager.default.fileExists(atPath: canary))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "work", "backend": "omlx/qwen",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: try configured())

        let accepted = try #require(replies[2])
        #expect(!accepted.text.contains("a workspace is the directory a WORKER is started in"), """
            the workspace gate refused the one workspace a model dispatch can honour: \
            \(accepted.text)
            """)
        #expect(!accepted.isError,
                "a null workspace was refused by something: \(accepted.text)")
        #expect(identifier(accepted).hasPrefix("d_"),
                "the dispatch was admitted and given an identifier: \(accepted.text)")

        let ending = try #require(replies[3])
        let record = ending.text
        #expect(record.contains("state: failed"),
                "the dispatch ended on the endpoint, not on the workspace gate: \(record)")
        #expect(record.contains("workspace: none"),
                "no directory action was applied, and the record says so: \(record)")
        #expect(!FileManager.default.fileExists(atPath: canary))
    }
//: @use-case:end dispatch.workspace.an_endpoint_refuses_provisioning_before_anything_is_created

//: @use-case:dispatch.start.a_provisioned_worktree_is_fresh_and_belongs_to_one_dispatch
    @Test func `two provisioned dispatches receive distinct fresh directories`() throws {
        #expect(!FileManager.default.fileExists(atPath: canary))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "report the first location", "backend": "location",
                          "workspace": "provisioned"]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_status", ["id": identifier(replies[2])]) },
            { _ in .call(id: 5, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "report the second location", "backend": "location",
                          "workspace": "provisioned"]) },
            { replies in .call(id: 6, "dispatch_wait",
                               ["id": identifier(replies[5]), "timeout_seconds": 20]) },
            { replies in .call(id: 7, "dispatch_status", ["id": identifier(replies[5])]) },
        ], environment: try configured())

        let firstAccepted = try #require(replies[2])
        let secondAccepted = try #require(replies[5])
        try #require(!firstAccepted.isError, "the first provisioned dispatch was admitted")
        try #require(!secondAccepted.isError, "the second provisioned dispatch was admitted")
        let ids = [identifier(firstAccepted), identifier(secondAccepted)]
        #expect(ids.allSatisfy { $0.hasPrefix("d_") })
        #expect(Set(ids).count == 2, "two dispatches must mint distinct identifiers")

        for (id, endingIndex, statusIndex) in [(ids[0], 3, 4), (ids[1], 6, 7)] {
            let expected = workspaces.appendingPathComponent(id, isDirectory: true)
            let accepted = try #require(replies[endingIndex - 1])
            #expect(!accepted.text.contains(workspaces.path),
                    "the acknowledgement returns the identifier, not a caller-chosen pathname")

            let ending = try #require(replies[endingIndex])
            #expect(!ending.isError)
            let record = ending.text
            #expect(record.contains("state: succeeded"), "the pwd worker completed successfully")
            #expect(record.contains("workspace: \(expected.path)"),
                    "the caller learns cowork's choice from the recorded dispatch")
            let status = try #require(replies[statusIndex]).text
            #expect(status.contains("workspace: \(expected.path)"),
                    "status reads the provisioned path back from the durable record")
            let workerPath = spokenOnStdout(record)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            #expect(real(workerPath) == real(expected.path),
                    "the worker's own pwd is the provisioned directory recorded for this id")
            var isDirectory: ObjCBool = false
            #expect(FileManager.default.fileExists(atPath: expected.path,
                                                   isDirectory: &isDirectory))
            #expect(isDirectory.boolValue,
                    "the recorded path exists as a directory by the time the caller learns it")
            #expect(try entries(in: expected).isEmpty,
                    "the pwd worker received a fresh empty directory")
        }

        #expect(try directories(in: workspaces)
                == (ids + ["quarantine", "reclaiming"]).sorted(),
                "cowork retained one distinct provisioned directory per dispatch")
        #expect(dispatchDirectories(under: records).map(\.lastPathComponent).sorted()
                == ids.sorted(),
                "each provisioned directory belongs to one durable dispatch record")
        #expect(!FileManager.default.fileExists(atPath: canary))
    }

    /// A directory cowork provisioned belongs to the account cowork runs as,
    /// and to nobody else.
    ///
    /// "Fresh and belongs to one dispatch" is a claim about who may reach into
    /// it as much as about what is in it: a worker's whole working tree lives
    /// here, and a mode that lets another account write in it hands a second
    /// principal the directory the record says is one dispatch's.
    ///
    /// The path is read back off the durable record rather than rebuilt, so the
    /// mode measured is the mode of the directory a caller was actually told
    /// about; and the assertion is on the exact value the rule names rather
    /// than on any particular wrong one, because what a too-wide `mkdirat`
    /// leaves behind depends on the umask the server happened to inherit.
    @Test func `a provisioned directory is reachable by cowork's own account alone`() throws {
        #expect(!FileManager.default.fileExists(atPath: canary))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "report the location", "backend": "location",
                          "workspace": "provisioned"]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: try configured())

        let accepted = try #require(replies[2])
        try #require(!accepted.isError, """
            the provisioned dispatch was refused, so there is no directory to measure: \
            \(accepted.text)
            """)
        let record = try #require(replies[3]).text
        try #require(fact("state", in: record) == "succeeded", "\(record)")
        let provisioned = try #require(fact("workspace", in: record),
                                       "the record named no workspace: \(record)")
        try #require(provisioned
                     == workspaces.appendingPathComponent(identifier(accepted)).path, """
            the recorded path is not the one cowork provisioned, so the mode below would be \
            some other directory's: \(provisioned)
            """)

        // `lstat` on the name cowork published, because that name is what
        // anyone else on the machine would reach it by.
        var attributes = stat()
        try #require(lstat(provisioned, &attributes) == 0,
                     "the provisioned directory could not be examined: \(provisioned)")
        let mode = attributes.st_mode & 0o777
        #expect(mode == 0o700, """
            a provisioned directory must be exactly 0o700 — the owner's, whole, and nobody \
            else's; this one is 0o\(String(mode, radix: 8))
            """)
        #expect(mode & 0o070 == 0, """
            the GROUP half is open on a provisioned directory: every account in cowork's \
            group may reach one dispatch's working tree (0o\(String(mode, radix: 8)))
            """)
        #expect(mode & 0o007 == 0, """
            the OTHER half is open on a provisioned directory: every account on the machine \
            may reach one dispatch's working tree (0o\(String(mode, radix: 8)))
            """)
        #expect(!FileManager.default.fileExists(atPath: canary))
    }

    /// A string the provisioner could be asked to make a directory under.
    ///
    /// Cowork mints its own identifiers, so no served argument reaches here —
    /// but `DispatchID(value:)` is public precisely so a store can rebuild one
    /// it read back, and its own doc comment says nothing trusts the value. The
    /// string arriving at `provision` is therefore whatever is on disk, and
    /// "one dispatch's directory, under cowork's root" is a claim about that
    /// string being ONE path component.
    enum TheNameARecordCouldHandTheProvisioner: String, CaseIterable, Sendable {
        /// A name cowork itself would mint. The positive control, and the arm
        /// that stops the rule collapsing into "provision nothing, ever".
        case oneCoworkCouldHaveMinted
        /// A name that climbs OUT of the root, so what it makes is a sibling of
        /// everything cowork owns rather than a member of it.
        case oneClimbingOutOfTheRoot
        /// A name that descends into a namespace the reclaim protocol owns.
        case oneDescendingIntoANamespaceCoworkOwns
        /// A name a NUL cuts short. The one that actually bites: the separator
        /// arms above die at the record write, which cannot spell a pathname
        /// through a directory that is not there, but a NUL is invisible to
        /// Swift's own bookkeeping and truncates only at the C boundary — so
        /// every name the provisioner writes down, makes, and reports is a
        /// DIFFERENT one from the name it was asked for.
        case oneTruncatedByANulByte

        /// The exact string the identifier carries.
        var spelling: String {
            switch self {
            case .oneCoworkCouldHaveMinted: "d_C01LEGITIMATE"
            case .oneClimbingOutOfTheRoot: "../escaped-the-root"
            case .oneDescendingIntoANamespaceCoworkOwns: "quarantine/a-name-cowork-owns"
            case .oneTruncatedByANulByte: "d_C01TRUNCATED\u{0}and-a-tail"
            }
        }

        var isOnePathComponent: Bool { self == .oneCoworkCouldHaveMinted }
    }

    /// A provisioned leaf is ONE path component, and a name that is not one
    /// leaves nothing behind anywhere.
    ///
    /// The assertion is on the CONSEQUENCE rather than on a thrown error,
    /// because "refused" and "made something somewhere else" are not
    /// alternatives — a build can do both. So the records directory OUTSIDE
    /// cowork's root is listed before and after alongside the root itself and
    /// the two namespaces beneath it: a name that climbs out lands beside the
    /// root where a fence watching only its own root would never look, a name
    /// that descends lands under `quarantine/`, and a name a NUL truncates
    /// lands in the root under a spelling nobody asked for.
    ///
    /// Driven at `WorkspaceRoot` rather than through the served tool, and that
    /// is the honest layer rather than a convenient one: `dispatch` mints the
    /// identifier itself, so no caller can put a string here. What can is a
    /// record, which is exactly what `DispatchID(value:)` exists for. Same
    /// precedent as the resumed reclaim in the teardown journey — where the
    /// rule is only reachable underneath, the journey goes there.
    @Test(arguments: TheNameARecordCouldHandTheProvisioner.allCases)
    func `a provisioned leaf is one path component and nothing is made outside the root`(
        _ arm: TheNameARecordCouldHandTheProvisioner
    ) throws {
        #expect(!FileManager.default.fileExists(atPath: canary))
        let root = try WorkspaceRoot(at: workspaces)
        let quarantine = workspaces.appendingPathComponent("quarantine", isDirectory: true)
        let reclaiming = workspaces.appendingPathComponent("reclaiming", isDirectory: true)
        let besideTheRootBefore = try entries(in: records)
        let inTheRootBefore = try entries(in: workspaces)

        let provisioned = try? root.provision(for: DispatchID(value: arm.spelling))

        if arm.isOnePathComponent {
            let workspace = try #require(provisioned, """
                a name cowork itself could have minted was refused, so the refusals below are \
                satisfied by a build that provisions nothing at all
                """)
            #expect(real(workspace.path.path)
                    == real(workspaces.appendingPathComponent(arm.spelling).path), """
                    the directory was made somewhere other than the leaf that was asked for: \
                    \(workspace.path.path)
                    """)
            var isDirectory: ObjCBool = false
            #expect(FileManager.default.fileExists(atPath: workspace.path.path,
                                                   isDirectory: &isDirectory))
            #expect(isDirectory.boolValue, "the ordinary name produced a directory")
        } else {
            let inTheRootAfter = try entries(in: workspaces)
            let besideTheRootAfter = try entries(in: records)
            #expect(provisioned == nil, """
                a name that is not one path component was provisioned anyway, as \
                \(provisioned?.path.path ?? "nothing"): \(arm.rawValue)
                """)
            #expect(inTheRootAfter == inTheRootBefore, """
                cowork's root gained an entry from a name that is not one path component — a \
                name it would then report, reclaim, and delete under a spelling nobody asked \
                for: \(inTheRootAfter)
                """)
            #expect(besideTheRootAfter == besideTheRootBefore, """
                a name that is not one path component made something OUTSIDE cowork's \
                workspace root, where nothing cowork owns can ever reclaim it: \
                \(besideTheRootAfter)
                """)
            #expect(try entries(in: quarantine).isEmpty, """
                a name that is not one path component reached inside the quarantine namespace
                """)
            #expect(try entries(in: reclaiming).isEmpty, """
                a name that is not one path component reached inside the reclaiming namespace
                """)
        }
        #expect(!FileManager.default.fileExists(atPath: canary))
    }
//: @use-case:end dispatch.start.a_provisioned_worktree_is_fresh_and_belongs_to_one_dispatch
}
