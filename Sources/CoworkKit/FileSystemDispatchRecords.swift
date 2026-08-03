import Darwin
import Foundation

/// Dispatch records that outlive the process that wrote them (ADR 021).
///
/// One directory per dispatch, created exclusively, holding one record file
/// written by staging, flushing, and atomic rename. That shape is what makes
/// the promises hold together: an identifier already on disk is refused rather
/// than adopted, a reader sees a whole record or the previous one, and — the
/// part that actually earns the word durable — the bytes are on the device
/// before the call returns, not merely in a cache the power cut will eat.
///
/// It is private to its owner: directories `0700`, records `0600`. A dispatch's
/// task is the user's and nobody else's to read.
public final class FileSystemDispatchRecords: DispatchRecords, @unchecked Sendable {
    private let root: URL
    /// Serialises read-modify-write. The filesystem gives atomic *rename*, not
    /// at-most-once settlement: without this, two claimants both read a running
    /// record and both rename an ending over it.
    private let lock = NSLock()

    public init(root: URL) throws {
        self.root = root
        do {
            try FileManager.default.createDirectory(
                at: root, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            // A root that already existed keeps whatever mode it had, so set it
            // rather than assume: the store is private or it is not.
            try FileManager.default.setAttributes([.posixPermissions: 0o700],
                                                  ofItemAtPath: root.path)
        } catch {
            throw DispatchRecordFault.cannotWrite("store root \(root.path): \(error)")
        }
    }

    public func write(_ record: DispatchRecord) throws {
        try lock.withLock {
            let directory = self.directory(of: record.id)
            do {
                // Exclusive creation: this throws if the directory is there, so
                // an existing dispatch is never adopted as a new one
                // (ADR 021 clause 3).
                try FileManager.default.createDirectory(
                    at: directory, withIntermediateDirectories: false,
                    attributes: [.posixPermissions: 0o700])
            } catch let error as NSError
                where error.domain == NSCocoaErrorDomain
                && error.code == NSFileWriteFileExistsError {
                throw DispatchRecordRefusal.identifierAlreadyUsed(record.id)
            } catch {
                throw DispatchRecordFault.cannotWrite("reserving \(record.id.value): \(error)")
            }
            try install(record)
        }
    }

    public func start(_ id: DispatchID) throws {
        try lock.withLock {
            guard let existing = try read(id) else {
                throw DispatchRecordRefusal.noSuchRecord(id)
            }
            // Only from queued. A terminal record is not reopened, and a
            // running one is already where this would put it.
            guard existing.state == .queued else { return }
            try install(existing.started())
        }
    }

    public func settle(_ id: DispatchID, as verdict: Verdict, with output: RetainedOutput?) throws {
        guard verdict.state.isTerminal else {
            throw DispatchRecordRefusal.notAnEnding(verdict.state)
        }
        try lock.withLock {
            guard let existing = try read(id) else {
                throw DispatchRecordRefusal.noSuchRecord(id)
            }
            guard !existing.state.isTerminal else {
                throw DispatchRecordRefusal.alreadyTerminal(id, state: existing.state)
            }
            // The graph, not merely "non-terminal to terminal". A dispatch
            // nothing was handed cannot have succeeded (ADR 018 clause 1).
            guard existing.state.canEnd(as: verdict.state) else {
                throw DispatchRecordRefusal.illegalEnding(id, from: existing.state,
                                                          to: verdict.state)
            }
            try install(existing.settled(as: verdict, with: output))
        }
    }

    public func record(_ id: DispatchID) throws -> DispatchRecord? {
        try lock.withLock { try read(id) }
    }

    // MARK: -

    private func directory(of id: DispatchID) -> URL {
        root.appendingPathComponent(id.value)
    }

    private func file(of id: DispatchID) -> URL {
        directory(of: id).appendingPathComponent("record.json")
    }

    /// Write the whole record beside its destination, flush it to the device,
    /// rename it over, then flush the directory so the rename itself survives.
    ///
    /// Every step earns its place. Staging and renaming means a reader sees the
    /// old record or the new one, never half of either. Flushing the file means
    /// the bytes are really there. Flushing the directory means the *name* is
    /// really there — a rename recorded only in cache leaves a dispatch that
    /// was acknowledged and then vanished (ADR 021 clauses 4 and 6).
    private func install(_ record: DispatchRecord) throws {
        let destination = file(of: record.id)
        let directory = destination.deletingLastPathComponent()
        let staged = directory.appendingPathComponent("record.\(UUID().uuidString).staging")
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let encoded = try encoder.encode(Stored(record))

            // Created 0600 from the start rather than chmod-ed afterwards:
            // between the two there is a window where the task is readable by
            // anyone, and the task is the private part.
            guard FileManager.default.createFile(atPath: staged.path, contents: encoded,
                                                 attributes: [.posixPermissions: 0o600])
            else {
                throw DispatchRecordFault.cannotWrite("staging \(record.id.value)")
            }
            try flush(staged)
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: staged)
            try flush(directory)
        } catch let fault as DispatchRecordFault {
            try? FileManager.default.removeItem(at: staged)
            throw fault
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw DispatchRecordFault.cannotWrite("recording \(record.id.value): \(error)")
        }
    }

    /// Push what was written to the device. Without this the call returns on
    /// the strength of a cache, which is exactly the promise this store exists
    /// to keep.
    private func flush(_ url: URL) throws {
        let descriptor = open(url.path, O_RDONLY)
        guard descriptor >= 0 else {
            throw DispatchRecordFault.cannotWrite("opening \(url.path) to flush: errno \(errno)")
        }
        defer { close(descriptor) }
        guard fsync(descriptor) == 0 else {
            throw DispatchRecordFault.cannotWrite("flushing \(url.path): errno \(errno)")
        }
    }

    private func read(_ id: DispatchID) throws -> DispatchRecord? {
        let file = file(of: id)
        guard FileManager.default.fileExists(atPath: file.path) else {
            // A reserved directory with no record in it is the mark of a write
            // that died halfway. "Nothing was ever here" would be a different
            // statement, and an untrue one (ADR 021 clause 11).
            guard !FileManager.default.fileExists(atPath: directory(of: id).path) else {
                throw DispatchRecordFault.cannotRead("\(id.value) was reserved but never recorded")
            }
            return nil
        }
        do {
            return try JSONDecoder().decode(Stored.self, from: Data(contentsOf: file)).record()
        } catch let fault as DispatchRecordFault {
            throw fault
        } catch {
            // A record that cannot be read is a fault, never an absent
            // dispatch: the difference between "this never happened" and
            // "cowork cannot tell you what happened" is the whole product.
            throw DispatchRecordFault.cannotRead("reading \(id.value): \(error)")
        }
    }
}

/// The record as it sits on disk. Separate from `DispatchRecord` so the
/// in-memory type stays free to change shape without rewriting every stored
/// record, and so the stored form is something a person can read.
private struct Stored: Codable {
    let id: String
    let backend: String
    let task: String
    let workspacePath: String?
    let workspaceDevice: UInt64?
    let workspaceInode: UInt64?
    let state: DispatchState
    let verdictState: DispatchState?
    let verdictDiagnostics: [String]?
    let verdictStrength: Verdict.Strength?
    let output: RetainedOutput?

    init(_ record: DispatchRecord) {
        id = record.id.value
        backend = record.backend
        task = record.task
        workspacePath = record.workspace?.path
        workspaceDevice = record.workspace?.identity.device
        workspaceInode = record.workspace?.identity.inode
        state = record.state
        verdictState = record.verdict?.state
        verdictDiagnostics = record.verdict?.diagnostics
        verdictStrength = record.verdict?.strength
        output = record.output
    }

    /// Rebuild, refusing anything that contradicts itself. A stored state and
    /// a stored verdict that disagree cannot both be believed, and quietly
    /// preferring one turns a damaged record into a plausible lie.
    func record() throws -> DispatchRecord {
        let workspace = workspacePath.flatMap { path -> ResolvedWorkspace? in
            guard let device = workspaceDevice, let inode = workspaceInode else { return nil }
            return ResolvedWorkspace(path: path,
                                     identity: FileIdentity(device: device, inode: inode))
        }
        let rebuilt = DispatchRecord(id: DispatchID(value: id), backend: backend,
                                     task: task, workspace: workspace)

        guard let verdictState, let verdictStrength else {
            // Enumerated, not "anything non-terminal". Naming `running` alone
            // rejected exactly the queued record ADR 021 clause 4 exists to
            // preserve — but the opposite mistake is worse: a state this build
            // cannot reconstruct would come back as whatever the rebuild
            // happens to start as, silently. A record cowork cannot rebuild
            // faithfully is one it must refuse to rebuild at all.
            switch state {
            case .queued: return rebuilt
            case .running: return rebuilt.started()
            default:
                throw DispatchRecordFault.cannotRead(
                    "\(id) is recorded \(state.rawValue) with no verdict")
            }
        }
        guard state == verdictState else {
            throw DispatchRecordFault.cannotRead(
                "\(id) is recorded \(state.rawValue) but its verdict says \(verdictState.rawValue)")
        }
        return rebuilt.settled(as: Verdict(state: verdictState,
                                           diagnostics: verdictDiagnostics ?? [],
                                           strength: verdictStrength),
                               with: output)
    }
}
