import Darwin
import Foundation

public struct ProvisionedWorkspace: Sendable, Equatable {
    public let id: DispatchID
    public let path: URL
    public let identity: FileIdentity
}

public enum Reclamation: Sendable, Equatable {
    case removed
    case refusedBoundary
    case refusedNotCondemned
    case mismatch(repaired: Bool)
}

/// The root and its two destructive namespaces are held as directory
/// capabilities.  Once initialisation returns, no cleanup operation resolves
/// `quarantine` or `reclaiming` by pathname again.
public final class WorkspaceRoot: @unchecked Sendable {
    private static let directoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
    private static let provisionPrefix = ".workspace-provision."
    private static let condemnationPrefix = ".workspace-condemn."

    private let root: URL
    private let rootDescriptor: Int32
    private let quarantineDescriptor: Int32
    private let reclaimingDescriptor: Int32
    private let operationLock = NSLock()
    /// Records each disk barrier as it is issued. A test seam, inert when
    /// nothing is injected — production passes nothing and the six
    /// `F_FULLFSYNC` calls are unchanged. Observes rather than controls:
    /// whether a barrier runs is not this closure's to decide, and a test that
    /// could skip one would be changing durability under another name.
    private let observingBarriers: (@Sendable (WorkspaceBarrier) -> Void)?

    public init(at root: URL,
                observingBarriers: (@Sendable (WorkspaceBarrier) -> Void)? = nil) throws {
        self.observingBarriers = observingBarriers
        let normalizedRoot = root.standardizedFileURL
        try FileManager.default.createDirectory(at: normalizedRoot,
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let rootDescriptor = open(normalizedRoot.path, Self.directoryFlags)
        guard rootDescriptor >= 0 else { throw WorkspaceProvisioningError.operation("opening root") }

        do {
            try Self.makeDirectory("quarantine", in: rootDescriptor)
            try Self.makeDirectory("reclaiming", in: rootDescriptor)
            let quarantineDescriptor = openat(rootDescriptor, "quarantine", Self.directoryFlags)
            guard quarantineDescriptor >= 0 else {
                throw WorkspaceProvisioningError.operation("opening quarantine")
            }
            let reclaimingDescriptor = openat(rootDescriptor, "reclaiming", Self.directoryFlags)
            guard reclaimingDescriptor >= 0 else {
                close(quarantineDescriptor)
                throw WorkspaceProvisioningError.operation("opening reclaiming")
            }
            self.root = normalizedRoot
            self.rootDescriptor = rootDescriptor
            self.quarantineDescriptor = quarantineDescriptor
            self.reclaimingDescriptor = reclaimingDescriptor
        } catch {
            close(rootDescriptor)
            throw error
        }
    }

    deinit {
        close(reclaimingDescriptor)
        close(quarantineDescriptor)
        close(rootDescriptor)
    }

    /// Where this root lives, as the name it was opened under. A fact for the
    /// dispatch-time refusal that keeps caller grants OUT of this root (risk
    /// R2) — reclamation itself never resolves this name again.
    public var location: URL { root }

    public func provision(for id: DispatchID) throws -> ProvisionedWorkspace {
        operationLock.lock()
        defer { operationLock.unlock() }
        let name = try Self.checkedLeaf(id.value)
        let recordName = Self.provisionRecordName(for: name)

        // The name is durable before the directory exists.  The identity is
        // then installed immediately after mkdir/fstat, before it is returned.
        //
        // The claim record's own bytes look redundant, and by the usual test
        // they are: its only field is a copy of the file's name, and its
        // `identity` is nil by construction, which every reader refuses exactly
        // as it refuses an undecodable record.  Flushing them is not about the
        // bytes.  It is the last point at which a filesystem that cannot
        // promise the device (`ENOTSUP` on a network mount) is discovered
        // BEFORE the exclusive rename makes the claim permanent.  MEASURED
        // 2026-08-15: made to fail here, provisioning leaves nothing behind and
        // the id provisions again; made to fail one line later, at the
        // directory flush, the record survives and that dispatch id is refused
        // forever.  ADR 027 clause 7 is true because of where this barrier sits,
        // so do not move it or drop it.
        try writeRecord(ProvisionRecord(id: name, identity: nil), named: recordName,
                        exclusively: true,
                        issuing: .provisionClaim, then: .provisionClaimDirectory)
        guard mkdirat(rootDescriptor, name, 0o700) == 0 else {
            throw WorkspaceProvisioningError.operation("creating workspace")
        }

        var attributes = stat()
        guard fstatat(rootDescriptor, name, &attributes, AT_SYMLINK_NOFOLLOW) == 0,
              Self.isDirectory(attributes) else {
            throw WorkspaceProvisioningError.operation("identifying workspace")
        }
        let identity = Self.identity(of: attributes)
        try writeRecord(ProvisionRecord(id: name, identity: Identity(identity)),
                        named: recordName, exclusively: false,
                        issuing: .provisionIdentity, then: .provisionIdentityDirectory)
        return ProvisionedWorkspace(id: id, path: workspaceURL(named: name), identity: identity)
    }

    /// This slice has no successful-worker teardown.  Rollback is safe because
    /// it is only the pre-spawn path and therefore uses the same quarantine
    /// protocol without consulting containment.
    public func rollback(_ workspace: ProvisionedWorkspace) -> Reclamation {
        reclaim(workspace)
    }

    public func reclaim(_ workspace: ProvisionedWorkspace) -> Reclamation {
        operationLock.lock()
        defer { operationLock.unlock() }
        guard let name = try? Self.checkedLeaf(workspace.id.value),
              Self.canonicalPath(workspace.path) == Self.canonicalPath(workspaceURL(named: name)),
              let provision = readProvisionRecord(named: name),
              let recordedIdentity = provision.identity?.fileIdentity,
              recordedIdentity == workspace.identity else {
            return .refusedNotCondemned
        }

        let detachedName = "\(name)-\(UUID().uuidString)"
        guard Self.renameExclusive(from: rootDescriptor, name, to: quarantineDescriptor, detachedName) == 0 else {
            return errno == EXDEV ? .refusedBoundary : .refusedNotCondemned
        }

        guard let actualIdentity = identityOfDirectory(named: detachedName, in: quarantineDescriptor),
              actualIdentity == recordedIdentity else {
            let repaired = Self.renameExclusive(from: quarantineDescriptor, detachedName,
                                                to: rootDescriptor, name) == 0
            return .mismatch(repaired: repaired)
        }

        let condemnation = CondemnationRecord(leaf: detachedName, identity: Identity(actualIdentity))
        guard ensureCondemnation(condemnation) else { return .refusedNotCondemned }
        guard Self.renameExclusive(from: quarantineDescriptor, detachedName,
                                   to: reclaimingDescriptor, detachedName) == 0 else {
            return errno == EXDEV ? .refusedBoundary : .refusedNotCondemned
        }
        return deleteCondemned(named: detachedName, matching: actualIdentity)
    }

    /// Completes only work durable records authorize.  A live workspace has no
    /// condemnation record and is intentionally invisible to this sweep.
    public func sweep() -> [Reclamation] {
        operationLock.lock()
        defer { operationLock.unlock() }
        var outcomes: [Reclamation] = []

        guard let reclaiming = Self.entries(in: reclaimingDescriptor) else { return outcomes }
        for name in reclaiming {
            guard let condemnation = readCondemnationRecord(named: name),
                  condemnation.leaf == name else {
                outcomes.append(.refusedNotCondemned)
                continue
            }
            outcomes.append(deleteCondemned(named: name, matching: condemnation.identity.fileIdentity))
        }

        guard let quarantine = Self.entries(in: quarantineDescriptor) else { return outcomes }
        for name in quarantine {
            guard let provision = provisionRecord(forDetachedName: name),
                  let expected = provision.identity?.fileIdentity else {
                outcomes.append(.refusedNotCondemned)
                continue
            }
            guard let actual = identityOfDirectory(named: name, in: quarantineDescriptor), actual == expected else {
                let repaired = Self.renameExclusive(from: quarantineDescriptor, name,
                                                    to: rootDescriptor, provision.id) == 0
                outcomes.append(.mismatch(repaired: repaired))
                continue
            }
            let condemnation = CondemnationRecord(leaf: name, identity: Identity(actual))
            guard ensureCondemnation(condemnation) else {
                outcomes.append(.refusedNotCondemned)
                continue
            }
            guard Self.renameExclusive(from: quarantineDescriptor, name,
                                       to: reclaimingDescriptor, name) == 0 else {
                outcomes.append(errno == EXDEV ? .refusedBoundary : .refusedNotCondemned)
                continue
            }
            outcomes.append(deleteCondemned(named: name, matching: actual))
        }
        return outcomes
    }

    // MARK: - Durable records

    private func readProvisionRecord(named name: String) -> ProvisionRecord? {
        readRecord(named: Self.provisionRecordName(for: name), as: ProvisionRecord.self)
    }

    private func readCondemnationRecord(named detachedName: String) -> CondemnationRecord? {
        readRecord(named: Self.condemnationRecordName(for: detachedName), as: CondemnationRecord.self)
    }

    private func provisionRecord(forDetachedName name: String) -> ProvisionRecord? {
        guard let records = Self.entries(in: rootDescriptor) else { return nil }
        return records.compactMap { recordName in
            guard recordName.hasPrefix(Self.provisionPrefix),
                  let record = readRecord(named: recordName, as: ProvisionRecord.self) else { return nil }
            guard name.hasPrefix("\(record.id)-") else { return nil }
            return record
        }.max { $0.id.count < $1.id.count }
    }

    private func ensureCondemnation(_ record: CondemnationRecord) -> Bool {
        let name = Self.condemnationRecordName(for: record.leaf)
        if let existing = readRecord(named: name, as: CondemnationRecord.self) {
            return existing == record
        }
        do {
            try writeRecord(record, named: name, exclusively: true,
                            issuing: .condemnation, then: .condemnationDirectory)
            return true
        } catch {
            return false
        }
    }

    private func readRecord<Record: Decodable>(named name: String, as type: Record.Type) -> Record? {
        let descriptor = openat(rootDescriptor, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var bytes = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        let bufferSize = buffer.count
        while true {
            let count = buffer.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, bufferSize) }
            if count > 0 {
                bytes.append(buffer, count: Int(count))
            } else if count == 0 {
                break
            } else if errno != EINTR {
                return nil
            }
        }
        return try? JSONDecoder().decode(Record.self, from: bytes)
    }

    /// One record, installed the only way the three call sites install one:
    /// stage it, flush its bytes, rename it into place, flush the directory
    /// that names it. `issuing` and `then` name which pair of barriers that is,
    /// and are reported to the observer only after the drive has acknowledged.
    private func writeRecord<Record: Encodable>(_ record: Record, named name: String,
                                                 exclusively: Bool,
                                                 issuing recordBarrier: WorkspaceBarrier,
                                                 then directoryBarrier: WorkspaceBarrier) throws {
        let payload = try JSONEncoder().encode(record)
        let staging = ".workspace-stage-\(UUID().uuidString)"
        let descriptor = openat(rootDescriptor, staging,
                                O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw WorkspaceProvisioningError.operation("staging record") }
        var shouldRemoveStaging = true
        defer {
            close(descriptor)
            if shouldRemoveStaging { _ = unlinkat(rootDescriptor, staging, 0) }
        }

        try Self.writeAll(payload, to: descriptor)
        try flush(descriptor, description: "record", issuing: recordBarrier)
        if exclusively {
            guard Self.renameExclusive(from: rootDescriptor, staging, to: rootDescriptor, name) == 0 else {
                throw WorkspaceProvisioningError.operation("installing record")
            }
        } else {
            guard renameat(rootDescriptor, staging, rootDescriptor, name) == 0 else {
                throw WorkspaceProvisioningError.operation("replacing record")
            }
        }
        shouldRemoveStaging = false
        try flush(rootDescriptor, description: "record directory", issuing: directoryBarrier)
    }

    // MARK: - Descriptor-relative reclamation

    private func deleteCondemned(named name: String, matching identity: FileIdentity) -> Reclamation {
        guard identityOfDirectory(named: name, in: reclaimingDescriptor) == identity else {
            return .refusedNotCondemned
        }
        // A complete preflight prevents the nested-mount refusal path from
        // deleting ordinary siblings before it discovers the boundary.
        guard preflightTree(named: name, in: reclaimingDescriptor, device: identity.device) else {
            return .refusedBoundary
        }
        return removeTree(named: name, in: reclaimingDescriptor, device: identity.device)
            ? .removed : .refusedBoundary
    }

    private func preflightTree(named name: String, in parent: Int32, device: UInt64) -> Bool {
        var attributes = stat()
        guard fstatat(parent, name, &attributes, AT_SYMLINK_NOFOLLOW) == 0 else { return false }
        if !Self.isDirectory(attributes) { return true }
        // `fstatat` sees the mounted directory's own device without opening it.
        // Refuse here so even the boundary probe never holds a foreign volume.
        guard Self.device(of: attributes) == device else { return false }
        let descriptor = openat(parent, name, Self.directoryFlags)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        var opened = stat()
        guard fstat(descriptor, &opened) == 0, Self.device(of: opened) == device,
              let children = Self.entries(in: descriptor) else { return false }
        return children.allSatisfy { preflightTree(named: $0, in: descriptor, device: device) }
    }

    private func removeTree(named name: String, in parent: Int32, device: UInt64) -> Bool {
        var attributes = stat()
        guard fstatat(parent, name, &attributes, AT_SYMLINK_NOFOLLOW) == 0 else { return false }
        if !Self.isDirectory(attributes) {
            return unlinkat(parent, name, 0) == 0
        }
        let descriptor = openat(parent, name, Self.directoryFlags)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        var opened = stat()
        guard fstat(descriptor, &opened) == 0, Self.device(of: opened) == device,
              let children = Self.entries(in: descriptor) else { return false }
        for child in children where !removeTree(named: child, in: descriptor, device: device) {
            return false
        }
        return unlinkat(parent, name, AT_REMOVEDIR) == 0
    }

    private func identityOfDirectory(named name: String, in parent: Int32) -> FileIdentity? {
        var attributes = stat()
        guard fstatat(parent, name, &attributes, AT_SYMLINK_NOFOLLOW) == 0,
              Self.isDirectory(attributes) else { return nil }
        let descriptor = openat(parent, name, Self.directoryFlags)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        guard fstat(descriptor, &attributes) == 0 else { return nil }
        return Self.identity(of: attributes)
    }

    private func workspaceURL(named name: String) -> URL {
        root.appendingPathComponent(name, isDirectory: true)
    }

    /// One directory, named the one way gate 1 compares by. A records root can
    /// arrive spelled more than one legitimate way — `/private/var/folders/…`
    /// is what `/var/folders/…` resolves to, and any records root reached
    /// through a symlink has the same shape — so BOTH operands are put through
    /// this before they meet. MEASURED: comparing a standardized caller path
    /// against an unstandardized `root + name` refused every reclaim under a
    /// canonically-spelled root and leaked the directory, because
    /// `standardizedFileURL` drops a leading `/private` only once the path
    /// exists, which is true at reclaim and false at the `init` that recorded
    /// the root's spelling.
    ///
    /// Resolution reaches the leaf too, and does not weaken what follows: the
    /// detach and the delete go by `name` relative to descriptors held
    /// `O_NOFOLLOW`, and a symlink planted at the leaf meets the identity gate
    /// on the next lines as `.mismatch`, never as a removal.
    private static func canonicalPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private static func makeDirectory(_ name: String, in parent: Int32) throws {
        guard mkdirat(parent, name, 0o700) == 0 || errno == EEXIST else {
            throw WorkspaceProvisioningError.operation("creating \(name)")
        }
    }

    private static func checkedLeaf(_ name: String) throws -> String {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else {
            throw WorkspaceProvisioningError.operation("invalid workspace name")
        }
        return name
    }

    private static func provisionRecordName(for id: String) -> String { provisionPrefix + id }
    private static func condemnationRecordName(for leaf: String) -> String { condemnationPrefix + leaf }

    private static func renameExclusive(from sourceDirectory: Int32, _ source: String,
                                        to destinationDirectory: Int32, _ destination: String) -> Int32 {
        source.withCString { sourcePointer in
            destination.withCString { destinationPointer in
                renameatx_np(sourceDirectory, sourcePointer, destinationDirectory,
                             destinationPointer, UInt32(RENAME_EXCL))
            }
        }
    }

    private static func entries(in descriptor: Int32) -> [String]? {
        let copy = openat(descriptor, ".", directoryFlags)
        guard copy >= 0, let directory = fdopendir(copy) else {
            if copy >= 0 { close(copy) }
            return nil
        }
        defer { closedir(directory) }
        var result: [String] = []
        while true {
            errno = 0
            guard let entry = readdir(directory) else { return errno == 0 ? result : nil }
            let name = withUnsafePointer(to: entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: MemoryLayout.size(ofValue: entry.pointee.d_name)) {
                    String(cString: $0)
                }
            }
            if name != "." && name != ".." { result.append(name) }
        }
    }

    private static func writeAll(_ data: Data, to descriptor: Int32) throws {
        try data.withUnsafeBytes { rawBuffer in
            guard var base = rawBuffer.baseAddress else { return }
            var remaining = rawBuffer.count
            while remaining > 0 {
                let count = write(descriptor, base, remaining)
                if count > 0 {
                    remaining -= Int(count)
                    base = base.advanced(by: Int(count))
                } else if count < 0, errno == EINTR {
                    continue
                } else {
                    throw WorkspaceProvisioningError.operation("writing record")
                }
            }
        }
    }

    private func flush(_ descriptor: Int32, description: String,
                       issuing barrier: WorkspaceBarrier) throws {
        guard fcntl(descriptor, F_FULLFSYNC) != -1 else {
            throw WorkspaceProvisioningError.operation("flushing \(description)")
        }
        observingBarriers?(barrier)
    }

    private static func isDirectory(_ attributes: stat) -> Bool {
        (attributes.st_mode & S_IFMT) == S_IFDIR
    }

    private static func device(of attributes: stat) -> UInt64 {
        UInt64(UInt32(bitPattern: attributes.st_dev))
    }

    private static func identity(of attributes: stat) -> FileIdentity {
        FileIdentity(device: device(of: attributes), inode: UInt64(attributes.st_ino))
    }
}

private enum WorkspaceProvisioningError: Error {
    case operation(String)
}

private struct Identity: Codable, Equatable {
    let device: UInt64
    let inode: UInt64

    init(_ identity: FileIdentity) {
        device = identity.device
        inode = identity.inode
    }

    var fileIdentity: FileIdentity { FileIdentity(device: device, inode: inode) }
}

private struct ProvisionRecord: Codable {
    let id: String
    let identity: Identity?
}

private struct CondemnationRecord: Codable, Equatable {
    let leaf: String
    let identity: Identity
}
