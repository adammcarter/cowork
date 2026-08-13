@testable import CoworkKit
import Darwin
import Foundation
import Testing

@Suite
struct WorkspaceProvisioningTests {
    private static let canary = URL(fileURLWithPath: "/tmp/cowork-must-not-exist")

    private struct Fixture {
        let stage: URL
        let root: URL

        init() throws {
            #expect(!FileManager.default.fileExists(atPath: WorkspaceProvisioningTests.canary.path))
            stage = FileManager.default.temporaryDirectory
                .appendingPathComponent("workspace-provisioning-\(UUID().uuidString)")
            root = stage.appendingPathComponent("root")
            try FileManager.default.createDirectory(at: stage,
                                                    withIntermediateDirectories: false)
        }

        func remove() {
            // A boundary refusal deliberately leaves any mounted image in place,
            // so a tree may still hold a live mount here. `removeItem` cannot
            // delete across it (EPERM), so force-detach every volume mounted
            // under the stage before cleaning up. This is teardown only — the
            // behaviour under test has already been asserted by now.
            WorkspaceProvisioningTests.detachVolumes(under: stage)
            for attempt in 0..<10 {
                do {
                    try FileManager.default.removeItem(at: stage)
                    break
                } catch {
                    if attempt == 9 {
                        Issue.record("fixture cleanup failed: \(error)")
                    } else {
                        usleep(100_000)
                    }
                }
            }
            #expect(!FileManager.default.fileExists(atPath: stage.path))
            #expect(!FileManager.default.fileExists(atPath: WorkspaceProvisioningTests.canary.path))
        }
    }

    private enum HarnessError: Error, CustomStringConvertible {
        case operation(String)

        var description: String {
            switch self {
            case .operation(let detail): detail
            }
        }
    }

    private struct CommandResult {
        let status: Int32
        let output: Data
        let error: Data

        var diagnostic: String {
            String(decoding: error, as: UTF8.self)
        }
    }

    private final class AttachedImage {
        private(set) var device: String
        private var isAttached = true

        init(device: String) {
            self.device = device
        }

        @discardableResult
        func detach() -> Bool {
            guard isAttached else { return true }
            // MEASURED: once the mount point's parent has been renamed — which
            // is exactly what a detaching reclaim does — `hdiutil detach -force
            // <device>` and `diskutil eject force` both report "Resource busy"
            // indefinitely. `umount -f` on the volume's CURRENT path succeeds,
            // and the device can be released afterwards.
            if let path = WorkspaceProvisioningTests.mountPoint(ofDevice: device) {
                _ = WorkspaceProvisioningTests.run("/sbin/umount", ["-f", path])
            }
            _ = try? WorkspaceProvisioningTests.hdiutil(["detach", device])
            isAttached = false
            return WorkspaceProvisioningTests.mountPoint(ofDevice: device) == nil
        }
    }

    private final class EmptyDirectoryOccupier {
        private let process = Process()

        init(path: URL, stage: URL) throws {
            let ready = stage.appendingPathComponent("occupier-ready")
            let occupied = stage.appendingPathComponent("occupier-won")
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            process.arguments = ["-c", """
                import os, sys, time
                path, ready, occupied = sys.argv[1:]
                open(ready, "w").close()
                deadline = time.monotonic() + 10
                while time.monotonic() < deadline:
                    try:
                        os.mkdir(path, 0o700)
                        open(occupied, "w").close()
                        sys.exit(0)
                    except FileExistsError:
                        pass
                sys.exit(1)
                """, path.path, ready.path, occupied.path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()

            let deadline = Date().addingTimeInterval(5)
            while !FileManager.default.fileExists(atPath: ready.path),
                  process.isRunning,
                  Date() < deadline {
                usleep(1_000)
            }
            guard FileManager.default.fileExists(atPath: ready.path) else {
                stop()
                throw HarnessError.operation("the empty-directory occupier did not start")
            }
        }

        func waitUntilFinished() -> Int32 {
            process.waitUntilExit()
            return process.terminationStatus
        }

        func stop() {
            if process.isRunning {
                process.terminate()
                process.waitUntilExit()
            }
        }
    }

    /// Force-detach every volume mounted anywhere under `stage`. A boundary
    /// refusal leaves the staged image mounted inside `reclaiming/`, where the
    /// test body's own handle no longer knows its path — `mount` is the source
    /// of truth for what is still attached, and `umount -f` on the current path
    /// is the only removal measured to work after the parent was renamed.
    private static func detachVolumes(under stage: URL) {
        // The stage lives under /var, which mount reports as /private/var.
        let prefix = URL(fileURLWithPath: stage.standardizedFileURL.path)
            .resolvingSymlinksInPath().path
        for (device, path) in mountedVolumes() where
            path.hasPrefix(prefix + "/") || path == prefix {
            _ = run("/sbin/umount", ["-f", path])
            _ = try? hdiutil(["detach", device])
        }
    }

    /// Every `(device, mountPoint)` pair the kernel currently reports, parsed
    /// from `/sbin/mount`'s `/dev/diskNsM on /path (fstype, ...)` lines.
    private static func mountedVolumes() -> [(device: String, path: String)] {
        guard let listing = run("/sbin/mount", []) else { return [] }
        return listing.split(separator: "\n").compactMap { line in
            guard line.hasPrefix("/dev/"),
                  let onRange = line.range(of: " on "),
                  let parenRange = line.range(of: " (", options: .backwards),
                  onRange.upperBound <= parenRange.lowerBound else { return nil }
            return (device: String(line[line.startIndex..<onRange.lowerBound]),
                    path: String(line[onRange.upperBound..<parenRange.lowerBound]))
        }
    }

    private static func mountPoint(ofDevice device: String) -> String? {
        mountedVolumes().first { $0.device == device }?.path
    }

    @discardableResult
    private static func run(_ executable: String, _ arguments: [String]) -> String? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        process.waitUntilExit()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(),
                          as: UTF8.self)
        return process.terminationStatus == 0 ? text : nil
    }

    private static func identity(of url: URL) throws -> FileIdentity {
        var attributes = stat()
        guard lstat(url.path, &attributes) == 0 else {
            throw HarnessError.operation("lstat failed for \(url.path): errno \(errno)")
        }
        return FileIdentity(device: UInt64(UInt32(bitPattern: attributes.st_dev)),
                            inode: UInt64(attributes.st_ino))
    }

    private static func entries(in directory: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory,
                                                    includingPropertiesForKeys: nil)
    }

    private static func hdiutil(_ arguments: [String]) throws -> CommandResult {
        let process = Process()
        let output = Pipe()
        let error = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = error
        try process.run()
        process.waitUntilExit()
        return CommandResult(status: process.terminationStatus,
                             output: output.fileHandleForReading.readDataToEndOfFile(),
                             error: error.fileHandleForReading.readDataToEndOfFile())
    }

    private static func attachImage(at image: URL, mountPoint: URL) throws -> AttachedImage? {
        let create = try hdiutil(["create", "-quiet", "-ov", "-size", "16m",
                                  "-fs", "HFS+", "-volname", "cowork-\(UUID().uuidString)",
                                  image.path])
        guard create.status == 0 else {
            throw HarnessError.operation("hdiutil create failed: \(create.diagnostic)")
        }

        let attach = try hdiutil(["attach", "-plist", "-nobrowse", "-noautoopen",
                                  "-owners", "off", "-mountpoint", mountPoint.path,
                                  image.path])
        guard attach.status == 0,
              let plist = try? PropertyListSerialization.propertyList(from: attach.output,
                                                                       format: nil)
                  as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]],
              let device = entities.first(where: { $0["mount-point"] != nil })?["dev-entry"]
                  as? String else {
            _ = try? hdiutil(["detach", "-force", mountPoint.path])
            return nil
        }
        return AttachedImage(device: device)
    }

    @Test func provision() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let root = try WorkspaceRoot(at: fixture.root)
        let id = DispatchID(value: "d_PROVISION")

        let workspace = try root.provision(for: id)

        let rootedPrefix = fixture.root.standardizedFileURL.path + "/"
        #expect(workspace.id == id)
        #expect(workspace.path.standardizedFileURL.path.hasPrefix(rootedPrefix))
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: workspace.path.path,
                                               isDirectory: &isDirectory))
        #expect(isDirectory.boolValue)
        #expect(try Self.entries(in: workspace.path).isEmpty)
        #expect(try Self.identity(of: workspace.path) == workspace.identity)
    }

    @Test func provisionIsExclusiveAndNeverAdopts() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let root = try WorkspaceRoot(at: fixture.root)
        let firstID = DispatchID(value: "d_EXCLUSIVE")
        let first = try root.provision(for: firstID)
        let canary = first.path.appendingPathComponent("caller-owned")
        try "do not adopt or reset".write(to: canary, atomically: true, encoding: .utf8)

        #expect(throws: (any Error).self) {
            try root.provision(for: firstID)
        }
        let second = try root.provision(for: DispatchID(value: "d_EXCLUSIVE_OTHER"))

        #expect(first.path != second.path,
                "two dispatches must never receive the same provisioned directory")
        #expect(first.identity != second.identity)
        #expect(try String(contentsOf: canary, encoding: .utf8) == "do not adopt or reset",
                "an occupied provisioned name is refused, not adopted and emptied")
    }

    @Test func preserveSubstitute() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let root = try WorkspaceRoot(at: fixture.root)
        let workspace = try root.provision(for: DispatchID(value: "d_SWAP"))
        let original = fixture.stage.appendingPathComponent("original")
        try FileManager.default.moveItem(at: workspace.path, to: original)
        try FileManager.default.createDirectory(at: workspace.path,
                                                withIntermediateDirectories: false)
        let substituteCanary = workspace.path.appendingPathComponent("canary")
        try "different directory".write(to: substituteCanary, atomically: true,
                                        encoding: .utf8)

        let outcome = root.reclaim(workspace)

        #expect(outcome == .mismatch(repaired: true))
        #expect(try String(contentsOf: substituteCanary, encoding: .utf8) == "different directory")
        #expect(FileManager.default.fileExists(atPath: original.path))
        #expect(try Self.entries(in: fixture.root.appendingPathComponent("quarantine")).isEmpty)
    }

    @Test func refuseOccupiedRepair() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let root = try WorkspaceRoot(at: fixture.root)
        let workspace = try root.provision(for: DispatchID(value: "d_REPAIR"))
        let original = fixture.stage.appendingPathComponent("original")
        try FileManager.default.moveItem(at: workspace.path, to: original)
        try FileManager.default.createDirectory(at: workspace.path,
                                                withIntermediateDirectories: false)
        try "stranded substitute".write(to: workspace.path.appendingPathComponent("canary"),
                                        atomically: true, encoding: .utf8)
        let occupier = try EmptyDirectoryOccupier(path: workspace.path, stage: fixture.stage)
        defer { occupier.stop() }

        let outcome = root.reclaim(workspace)

        #expect(occupier.waitUntilFinished() == 0,
                "an empty directory must take the live name before repair")
        #expect(outcome == .mismatch(repaired: false))
        #expect(try Self.entries(in: workspace.path).isEmpty,
                "repair must not replace even an empty directory")
        let quarantine = fixture.root.appendingPathComponent("quarantine")
        let stranded = try #require(try Self.entries(in: quarantine).first)
        #expect(try String(contentsOf: stranded.appendingPathComponent("canary"),
                           encoding: .utf8) == "stranded substitute")
        #expect(FileManager.default.fileExists(atPath: original.path))
    }

    @Test func rollback() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let root = try WorkspaceRoot(at: fixture.root)
        let workspace = try root.provision(for: DispatchID(value: "d_ROLLBACK"))

        let outcome = root.rollback(workspace)

        #expect(outcome == .removed)
        #expect(!FileManager.default.fileExists(atPath: workspace.path.path))
    }

    @Test func rollbackPreservesSubstitute() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let root = try WorkspaceRoot(at: fixture.root)
        let workspace = try root.provision(for: DispatchID(value: "d_ROLLBACK_SWAP"))
        let createdTree = fixture.stage.appendingPathComponent("rollback-created-tree")
        try FileManager.default.moveItem(at: workspace.path, to: createdTree)
        try FileManager.default.createDirectory(at: workspace.path,
                                                withIntermediateDirectories: false)
        let substituteCanary = workspace.path.appendingPathComponent("canary")
        try "rollback must not delete me".write(to: substituteCanary, atomically: true,
                                                encoding: .utf8)

        let outcome = root.rollback(workspace)

        #expect(outcome == .mismatch(repaired: true))
        #expect(try String(contentsOf: substituteCanary, encoding: .utf8)
                == "rollback must not delete me")
        #expect(FileManager.default.fileExists(atPath: createdTree.path))
        #expect(try Self.entries(in: fixture.root.appendingPathComponent("quarantine")).isEmpty)
    }

    @Test func sweepCondemned() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let root = try WorkspaceRoot(at: fixture.root)
        let recorded = try root.provision(for: DispatchID(value: "d_RECORDED"))
        let undetached = try root.provision(for: DispatchID(value: "d_UNDETACHED"))
        let reclaiming = fixture.root.appendingPathComponent("reclaiming")
        let unrecorded = reclaiming.appendingPathComponent("unrecorded")
        try FileManager.default.createDirectory(at: unrecorded,
                                                withIntermediateDirectories: false)
        let mountPoint = recorded.path.appendingPathComponent("mounted")
        try FileManager.default.createDirectory(at: mountPoint,
                                                withIntermediateDirectories: false)
        guard let image = try Self.attachImage(
            at: fixture.stage.appendingPathComponent("sweep.dmg"),
            mountPoint: mountPoint
        ) else {
            try Test.cancel("hdiutil could not attach the sweep fixture")
        }
        defer { image.detach() }
        try "mounted".write(to: mountPoint.appendingPathComponent("canary"), atomically: true,
                            encoding: .utf8)

        #expect(root.reclaim(recorded) == .refusedBoundary)
        let condemned = try #require(try Self.entries(in: reclaiming)
            .first(where: { $0.lastPathComponent != unrecorded.lastPathComponent }))
        #expect(FileManager.default.fileExists(
            atPath: condemned.appendingPathComponent("mounted/canary").path))
        try #require(image.detach(), "the staged volume could not be detached before sweep")

        let restarted = try WorkspaceRoot(at: fixture.root)
        let outcomes = restarted.sweep()

        #expect(outcomes.contains(.removed))
        #expect(outcomes.contains(.refusedNotCondemned))
        #expect(!FileManager.default.fileExists(atPath: condemned.path))
        #expect(FileManager.default.fileExists(atPath: unrecorded.path))
        #expect(FileManager.default.fileExists(atPath: undetached.path.path),
                "a tree never detached remains on the safe side of the sweep")
    }

    @Test func sweepStrandedQuarantine() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let root = try WorkspaceRoot(at: fixture.root)
        let matching = try root.provision(for: DispatchID(value: "d_STRANDED_MATCH"))
        let mismatching = try root.provision(for: DispatchID(value: "d_STRANDED_MISMATCH"))
        let quarantine = fixture.root.appendingPathComponent("quarantine")
        let matchingStranded = quarantine
            .appendingPathComponent("\(matching.id.value)-crash")
        let mismatchingStranded = quarantine
            .appendingPathComponent("\(mismatching.id.value)-crash")
        try FileManager.default.moveItem(at: matching.path, to: matchingStranded)

        let createdTree = fixture.stage.appendingPathComponent("created-tree")
        try FileManager.default.moveItem(at: mismatching.path, to: createdTree)
        try FileManager.default.createDirectory(at: mismatching.path,
                                                withIntermediateDirectories: false)
        let strangerCanary = mismatching.path.appendingPathComponent("canary")
        try "stranger survived the crash".write(to: strangerCanary, atomically: true,
                                                 encoding: .utf8)
        try FileManager.default.moveItem(at: mismatching.path, to: mismatchingStranded)

        let restarted = try WorkspaceRoot(at: fixture.root)
        let outcomes = restarted.sweep()

        #expect(outcomes.filter { $0 == .removed }.count == 1,
                "the matching creation identity is condemned and reported removed")
        #expect(outcomes.filter { $0 == .mismatch(repaired: true) }.count == 1,
                "the mismatch is reported even though its original name was repaired")
        #expect(!FileManager.default.fileExists(atPath: matchingStranded.path))
        #expect(!FileManager.default.fileExists(atPath: mismatchingStranded.path))
        #expect(try String(contentsOf: strangerCanary, encoding: .utf8)
                == "stranger survived the crash")
        #expect(FileManager.default.fileExists(atPath: createdTree.path),
                "the directory whose creation identity was recorded is not the stranger")
    }

    @Test func sweepRefusesOccupiedRepair() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let root = try WorkspaceRoot(at: fixture.root)
        let workspace = try root.provision(for: DispatchID(value: "d_STRANDED_OCCUPIED"))
        let createdTree = fixture.stage.appendingPathComponent("occupied-created-tree")
        try FileManager.default.moveItem(at: workspace.path, to: createdTree)
        try FileManager.default.createDirectory(at: workspace.path,
                                                withIntermediateDirectories: false)
        let strangerCanary = workspace.path.appendingPathComponent("canary")
        try "stranded mismatch".write(to: strangerCanary, atomically: true, encoding: .utf8)
        let quarantine = fixture.root.appendingPathComponent("quarantine")
        let stranded = quarantine.appendingPathComponent("\(workspace.id.value)-crash")
        try FileManager.default.moveItem(at: workspace.path, to: stranded)
        try FileManager.default.createDirectory(at: workspace.path,
                                                withIntermediateDirectories: false)

        let restarted = try WorkspaceRoot(at: fixture.root)
        let outcomes = restarted.sweep()

        #expect(outcomes == [.mismatch(repaired: false)])
        #expect(try Self.entries(in: workspace.path).isEmpty,
                "repair must not replace even an empty directory after restart")
        #expect(try String(contentsOf: stranded.appendingPathComponent("canary"),
                           encoding: .utf8) == "stranded mismatch")
        #expect(FileManager.default.fileExists(atPath: createdTree.path))
    }

//: @use-case:dispatch.workspace.a_reclaim_that_cannot_proceed_safely_refuses_rather_than_falling_back
    @Test func refuseCrossVolume() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let root = try WorkspaceRoot(at: fixture.root)
        let workspace = try root.provision(for: DispatchID(value: "d_CROSS_VOLUME"))
        guard let image = try Self.attachImage(
            at: fixture.stage.appendingPathComponent("cross-volume.dmg"),
            mountPoint: workspace.path
        ) else {
            try Test.cancel("hdiutil could not attach the cross-volume fixture")
        }
        defer { image.detach() }
        let mountedCanary = workspace.path.appendingPathComponent("canary")
        try "foreign volume".write(to: mountedCanary, atomically: true, encoding: .utf8)

        let outcome = root.reclaim(workspace)

        #expect(outcome == .refusedBoundary)
        #expect(try String(contentsOf: mountedCanary, encoding: .utf8) == "foreign volume")
        #expect(FileManager.default.fileExists(atPath: workspace.path.path))
        #expect(try Self.entries(in: fixture.root.appendingPathComponent("quarantine")).isEmpty,
                "EXDEV refuses the detach; it does not copy into quarantine")
        #expect(try Self.entries(in: fixture.root.appendingPathComponent("reclaiming")).isEmpty,
                "EXDEV refuses the detach; it does not copy into reclaiming")
    }

    @Test func refuseNestedVolume() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let root = try WorkspaceRoot(at: fixture.root)
        let workspace = try root.provision(for: DispatchID(value: "d_NESTED_VOLUME"))
        let ordinaryCanary = workspace.path.appendingPathComponent("ordinary-canary")
        try "same-device content".write(to: ordinaryCanary, atomically: true, encoding: .utf8)
        let mountPoint = workspace.path.appendingPathComponent("mounted")
        try FileManager.default.createDirectory(at: mountPoint,
                                                withIntermediateDirectories: false)
        guard let image = try Self.attachImage(
            at: fixture.stage.appendingPathComponent("nested-volume.dmg"),
            mountPoint: mountPoint
        ) else {
            try Test.cancel("hdiutil could not attach the nested-volume fixture")
        }
        defer { image.detach() }
        try "do not delete".write(to: mountPoint.appendingPathComponent("canary"),
                                  atomically: true, encoding: .utf8)

        let outcome = root.reclaim(workspace)

        #expect(outcome == .refusedBoundary)
        #expect(!FileManager.default.fileExists(atPath: workspace.path.path),
                "the top-level detach must succeed before descent reaches the boundary")
        let reclaiming = fixture.root.appendingPathComponent("reclaiming")
        let stranded = try #require(try Self.entries(in: reclaiming).first)
        #expect(try String(contentsOf: stranded.appendingPathComponent("mounted/canary"),
                           encoding: .utf8) == "do not delete")
        #expect(try String(contentsOf: stranded.appendingPathComponent("ordinary-canary"),
                           encoding: .utf8) == "same-device content",
                "a boundary refusal retains the whole detached tree, not a partial deletion")
    }
//: @use-case:end dispatch.workspace.a_reclaim_that_cannot_proceed_safely_refuses_rather_than_falling_back

    @Test func holdsSubdirectoryDescriptors() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let root = try WorkspaceRoot(at: fixture.root)
        let workspace = try root.provision(for: DispatchID(value: "d_HELD_SUBDIRECTORIES"))
        let quarantine = fixture.root.appendingPathComponent("quarantine")
        let reclaiming = fixture.root.appendingPathComponent("reclaiming")
        let heldQuarantine = fixture.stage.appendingPathComponent("held-quarantine")
        let heldReclaiming = fixture.stage.appendingPathComponent("held-reclaiming")
        try FileManager.default.moveItem(at: quarantine, to: heldQuarantine)
        try FileManager.default.moveItem(at: reclaiming, to: heldReclaiming)

        let mountPoint = fixture.stage.appendingPathComponent("redirected")
        try FileManager.default.createDirectory(at: mountPoint,
                                                withIntermediateDirectories: false)
        guard let image = try Self.attachImage(
            at: fixture.stage.appendingPathComponent("descriptor-redirect.dmg"),
            mountPoint: mountPoint
        ) else {
            try Test.cancel("hdiutil could not attach the descriptor fixture")
        }
        defer { image.detach() }
        let redirectedQuarantine = mountPoint.appendingPathComponent("quarantine")
        let redirectedReclaiming = mountPoint.appendingPathComponent("reclaiming")
        try FileManager.default.createDirectory(at: redirectedQuarantine,
                                                withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: redirectedReclaiming,
                                                withIntermediateDirectories: false)
        let quarantineCanary = redirectedQuarantine.appendingPathComponent("canary")
        let reclaimingCanary = redirectedReclaiming.appendingPathComponent("canary")
        try "wrong quarantine".write(to: quarantineCanary, atomically: true, encoding: .utf8)
        try "wrong reclaiming".write(to: reclaimingCanary, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: quarantine,
                                                  withDestinationURL: redirectedQuarantine)
        try FileManager.default.createSymbolicLink(at: reclaiming,
                                                  withDestinationURL: redirectedReclaiming)

        let outcome = root.reclaim(workspace)

        #expect(outcome == .removed)
        #expect(!FileManager.default.fileExists(atPath: workspace.path.path))
        #expect(try Self.entries(in: heldQuarantine).isEmpty)
        #expect(try Self.entries(in: heldReclaiming).isEmpty)
        #expect(try String(contentsOf: quarantineCanary, encoding: .utf8) == "wrong quarantine")
        #expect(try String(contentsOf: reclaimingCanary, encoding: .utf8) == "wrong reclaiming")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: quarantine.path)
                == redirectedQuarantine.path)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: reclaiming.path)
                == redirectedReclaiming.path)
    }

    @Test func ignoreSymlink() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let root = try WorkspaceRoot(at: fixture.root)
        let workspace = try root.provision(for: DispatchID(value: "d_SYMLINK"))
        let original = fixture.stage.appendingPathComponent("original")
        try FileManager.default.moveItem(at: workspace.path, to: original)
        let target = fixture.stage.appendingPathComponent("symlink-target")
        try FileManager.default.createDirectory(at: target,
                                                withIntermediateDirectories: false)
        let targetCanary = target.appendingPathComponent("canary")
        try "outside tree".write(to: targetCanary, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: workspace.path,
                                                  withDestinationURL: target)

        let outcome = root.reclaim(workspace)

        #expect(outcome == .mismatch(repaired: true))
        #expect(try String(contentsOf: targetCanary, encoding: .utf8) == "outside tree")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: workspace.path.path)
                == target.path)
        #expect(FileManager.default.fileExists(atPath: original.path))
    }

    @Test func ignoreDescendantSymlink() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let root = try WorkspaceRoot(at: fixture.root)
        let workspace = try root.provision(for: DispatchID(value: "d_DESCENDANT_SYMLINK"))
        let target = fixture.stage.appendingPathComponent("descendant-symlink-target")
        try FileManager.default.createDirectory(at: target,
                                                withIntermediateDirectories: false)
        let targetCanary = target.appendingPathComponent("canary")
        try "outside condemned tree".write(to: targetCanary, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(
            at: workspace.path.appendingPathComponent("link"),
            withDestinationURL: target
        )

        let outcome = root.reclaim(workspace)

        #expect(outcome == .removed)
        #expect(!FileManager.default.fileExists(atPath: workspace.path.path))
        #expect(try String(contentsOf: targetCanary, encoding: .utf8)
                == "outside condemned tree")
    }

    /// One directory, spelled two legitimate ways. `/var/folders/…` is the
    /// symlink macOS hands out; `/private/var/folders/…` is what it resolves
    /// to, and it is what a caller that canonicalises its own paths hands
    /// cowork. Reclamation must behave identically through either name.
    private enum RootSpelling: String, CaseIterable, CustomStringConvertible {
        case symlinked
        case canonical

        var description: String { rawValue }

        func spell(_ url: URL) throws -> URL {
            switch self {
            case .symlinked:
                return url
            case .canonical:
                guard url.path.hasPrefix("/var/") || url.path.hasPrefix("/tmp/") else {
                    throw HarnessError.operation(
                        "the temporary root is not a /private-backed path: \(url.path)")
                }
                return URL(fileURLWithPath: "/private" + url.path)
            }
        }
    }

    /// Rollback is reclaim's pre-spawn caller and shares its every gate, so
    /// each boundary case is asked of both entry points rather than of the one
    /// that happened to be written first.
    private enum Reclaimer: String, CaseIterable, CustomStringConvertible {
        case reclaim
        case rollback

        var description: String { rawValue }

        func callAsFunction(_ root: WorkspaceRoot, _ workspace: ProvisionedWorkspace) -> Reclamation {
            switch self {
            case .reclaim: return root.reclaim(workspace)
            case .rollback: return root.rollback(workspace)
            }
        }
    }

    @Test(arguments: Reclaimer.allCases, RootSpelling.allCases)
    private func reclaimThroughEitherRootSpelling(_ reclaimer: Reclaimer,
                                          _ spelling: RootSpelling) throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let root = try WorkspaceRoot(at: spelling.spell(fixture.root))
        let workspace = try root.provision(for: DispatchID(value: "d_ROOT_SPELLING"))
        #expect(FileManager.default.fileExists(atPath: workspace.path.path))

        let outcome = reclaimer(root, workspace)

        #expect(outcome == .removed,
                "the same directory named two legitimate ways is the same directory")
        #expect(!FileManager.default.fileExists(atPath: workspace.path.path))
        #expect(!FileManager.default.fileExists(
            atPath: fixture.root.appendingPathComponent("d_ROOT_SPELLING").path),
                "a refusal that reads as a removal would leak the directory silently")
    }

    /// A records root reached through ANY symlink, not just `/private`: the
    /// root is opened under one name and the workspace is named under the
    /// other. Both name one directory, and gate 1 resolves before it compares.
    @Test(arguments: Reclaimer.allCases)
    private func reclaimThroughSymlinkedRoot(_ reclaimer: Reclaimer) throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let records = fixture.stage.appendingPathComponent("records")
        try FileManager.default.createDirectory(at: records,
                                                withIntermediateDirectories: false)
        let link = fixture.stage.appendingPathComponent("records-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: records)

        let root = try WorkspaceRoot(at: link.appendingPathComponent("workspaces"))
        let provisioned = try root.provision(for: DispatchID(value: "d_SYMLINKED_ROOT"))
        let underRealName = records.appendingPathComponent("workspaces/d_SYMLINKED_ROOT")
        #expect(FileManager.default.fileExists(atPath: underRealName.path))
        let workspace = ProvisionedWorkspace(id: provisioned.id, path: underRealName,
                                             identity: provisioned.identity)

        let outcome = reclaimer(root, workspace)

        #expect(outcome == .removed)
        #expect(!FileManager.default.fileExists(atPath: underRealName.path))
    }

    /// The refusal gate 1 exists to fire still fires. Everything else about
    /// this workspace is genuine — the id, the record, the identity — so the
    /// path is the only thing that can refuse it.
    @Test(arguments: Reclaimer.allCases)
    private func refusePathOutsideRoot(_ reclaimer: Reclaimer) throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let root = try WorkspaceRoot(at: fixture.root)
        let provisioned = try root.provision(for: DispatchID(value: "d_OUTSIDE_ROOT"))
        let outsider = fixture.stage.appendingPathComponent("outside-the-root")
        try FileManager.default.createDirectory(at: outsider,
                                                withIntermediateDirectories: false)
        let outsiderCanary = outsider.appendingPathComponent("canary")
        try "outside cowork's root".write(to: outsiderCanary, atomically: true, encoding: .utf8)
        let workspace = ProvisionedWorkspace(id: provisioned.id, path: outsider,
                                             identity: provisioned.identity)

        let outcome = reclaimer(root, workspace)

        #expect(outcome == .refusedNotCondemned)
        #expect(try String(contentsOf: outsiderCanary, encoding: .utf8)
                == "outside cowork's root")
        #expect(FileManager.default.fileExists(atPath: provisioned.path.path),
                "a refusal always keeps the directory")
        #expect(try Self.entries(in: fixture.root.appendingPathComponent("quarantine")).isEmpty)
        #expect(try Self.entries(in: fixture.root.appendingPathComponent("reclaiming")).isEmpty)
    }
}
