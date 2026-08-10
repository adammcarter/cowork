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
            do {
                try FileManager.default.removeItem(at: stage)
            } catch {
                Issue.record("fixture cleanup failed: \(error)")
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
            guard let result = try? WorkspaceProvisioningTests.hdiutil(["detach", "-force", device]),
                  result.status == 0 else {
                return false
            }
            isAttached = false
            return true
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

        let outcomes = root.sweep()

        #expect(outcomes.contains(.removed))
        #expect(outcomes.contains(.refusedNotCondemned))
        #expect(!FileManager.default.fileExists(atPath: condemned.path))
        #expect(FileManager.default.fileExists(atPath: unrecorded.path))
        #expect(FileManager.default.fileExists(atPath: undetached.path.path),
                "a tree never detached remains on the safe side of the sweep")
    }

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
        #expect(try Self.entries(in: fixture.root.appendingPathComponent("reclaiming")).isEmpty,
                "EXDEV refuses the detach; it does not copy into reclaiming")
    }

    @Test func refuseNestedVolume() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let root = try WorkspaceRoot(at: fixture.root)
        let workspace = try root.provision(for: DispatchID(value: "d_NESTED_VOLUME"))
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
}
