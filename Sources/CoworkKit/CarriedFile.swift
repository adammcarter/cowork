import Foundation

/// A file cowork writes for ONE dispatch, under its own records, and takes away
/// again — CLAIMED, never merely written.
///
/// Two of these exist now: the standing carrier a worker re-reads every turn,
/// and the MCP config a harness is pointed at. They are different files with
/// different contents and different reasons, and the mechanics of owning one
/// are identical — which is why the mechanics live here rather than in each of
/// them. The dangerous half is the removal: an identity-checked `unlinkat`
/// through a held directory descriptor is a deletion primitive, and a second
/// copy of it is a second place for it to be pointed at the wrong thing.
///
/// ```
///   an enclosure of its own, 0700, minted under the dispatch's directory
///   created exclusively and never following a symlink
///   a path that already exists is a REFUSAL, never something to adopt
///   the enclosure is then sealed 0500, so the entry cannot be swapped at all
///   cowork unlinks the file IDENTITY it created, never whatever now sits at
///     the name — a worker may have replaced it
/// ```
///
/// **It lives under cowork's own records and never in the caller's tree.** A
/// file sitting in the workspace for the worker's whole life is a file an agent
/// will commit: these workers run `git add -A && git commit` as ordinary
/// behaviour, and `0600` does not stop the same user's git from staging it.
/// Removing it at settlement is far too late — the commit already happened.
final class CarriedFile: Sendable {

    /// What claiming a path came to. A refusal carries its reason because the
    /// dispatch ends on it, and "cowork could not do its part" is worthless
    /// without saying which part.
    enum Claiming {
        case claimed(CarriedFile)
        case refused(String)
    }

    /// What taking the file away came to, as an outcome cowork OBSERVED.
    ///
    /// Three words rather than a boolean, so a settlement cannot report a
    /// removal it did not perform and a caller can branch on which happened.
    enum Cleanup: String, Equatable, Sendable {
        case removed
        case alreadyAbsent = "already_absent"
        case failed
    }

    /// The name the worker is pointed at. A weaker fact than the descriptor
    /// beside it, and reported rather than acted on.
    let path: String
    /// What makes it THAT file. Read from the descriptor cowork created, never
    /// from the name — taken from the name it would be a claim about whatever
    /// answers to that string now.
    let identity: FileIdentity
    /// The enclosure, held open from the claim to the cleanup.
    ///
    /// Held rather than reopened, because cleanup must not re-resolve a path a
    /// worker has had the whole dispatch to interfere with: every component
    /// above the file stays the one cowork claimed under, whatever the names
    /// point at by then.
    private let directory: OpenDirectory

    private init(path: String, identity: FileIdentity, directory: OpenDirectory) {
        self.path = path
        self.identity = identity
        self.directory = directory
    }

    /// Claim a file for this dispatch under the directory its record lives in,
    /// and write `bytes` into it whole.
    ///
    /// Whole means every byte: cowork does not truncate, reformat or partially
    /// deliver what it carries, so a short write is a refusal rather than a
    /// smaller file.
    static func claiming(_ bytes: [UInt8], named filename: String,
                         inside enclosureName: String,
                         under dispatchDirectory: URL) -> Claiming {
        // A directory of its own, holding nothing else — which is what lets the
        // write bit come off it below without locking cowork out of the record
        // and the sealed output that live beside it.
        let enclosure = dispatchDirectory.appendingPathComponent(enclosureName)
        if mkdir(enclosure.path, 0o700) != 0, errno != EEXIST {
            return .refused("\(enclosure.path) could not be minted: \(reason())")
        }
        let directory = open(enclosure.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard directory >= 0 else {
            return .refused("\(enclosure.path) could not be opened: \(reason())")
        }
        let held = OpenDirectory(directory)
        // O_EXCL and O_NOFOLLOW together: exclusive creation is what makes an
        // existing path a REFUSAL rather than something to overwrite, and it is
        // also what stops the final component being a symlink pointing back into
        // the caller's tree.
        let file = openat(directory, filename,
                          O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else {
            let why = reason()
            held.close()
            return .refused("\(enclosure.appendingPathComponent(filename).path) "
                + "could not be claimed: \(why)")
        }
        defer { close(file) }

        var written = 0
        while written < bytes.count {
            let put = bytes[written...].withUnsafeBufferPointer {
                Darwin.write(file, $0.baseAddress, $0.count)
            }
            // A signal is not a failure to write; anything else is, and a
            // partial file is content cowork would be delivering in pieces.
            if put < 0, errno == EINTR { continue }
            guard put > 0 else {
                let why = reason()
                held.close()
                _ = unlinkat(directory, filename, 0)
                return .refused("\(bytes.count) bytes could not be written whole: \(why)")
            }
            written += put
        }

        var attributes = stat()
        guard fstat(file, &attributes) == 0 else {
            let why = reason()
            held.close()
            _ = unlinkat(directory, filename, 0)
            return .refused("the file's identity could not be read: \(why)")
        }

        // THE SWAP IS MADE UNREPRESENTABLE, NOT MERELY DETECTED.
        //
        // An identity check answers "is this still my file?" and is worth
        // having, but it is a question asked and then acted on — two steps, with
        // a gap. Taking the write bit off the directory removes the OPERATION
        // instead: a worker cannot create, rename or unlink an entry in a
        // directory it may not write to, so there is nothing to swap and no gap
        // to swap in. `0o500` still lets the worker traverse and open the file,
        // which is the only thing it was ever given the path for.
        //
        // A deliberate same-uid worker can chmod this back — it runs as the user
        // and ADR 002 clause 10 says plainly that hostile same-uid isolation is
        // not a v1 goal. What this buys is that every ORDINARY path to the
        // hazard is closed by the filesystem rather than by cowork's vigilance,
        // and the identity check below stays as the second lock rather than the
        // only one.
        guard fchmod(directory, 0o500) == 0 else {
            let why = reason()
            held.close()
            _ = unlinkat(directory, filename, 0)
            return .refused("the file's directory could not be sealed: \(why)")
        }
        return .claimed(CarriedFile(path: enclosure.appendingPathComponent(filename).path,
                                    identity: identity(of: attributes), directory: held))
    }

    /// Take this dispatch's file away, and say what was observed.
    ///
    /// The directory descriptor is given up here and only here, so a carried
    /// file costs one descriptor for the life of its dispatch and never longer.
    func relinquish() -> Cleanup {
        defer { directory.close() }
        // The write bit goes back on before cowork removes its own file: the
        // seal is there to stop a WORKER swapping the entry, not to stop cowork
        // tidying up after it. Through the held descriptor, so this re-opens no
        // path a worker has had the dispatch to interfere with.
        directory.whileOpen { _ = fchmod($0, 0o700) }
        // `failed` for a handle already given up, because it is the honest
        // answer: nothing looked, so nothing may claim the file is gone.
        let name = URL(fileURLWithPath: path).lastPathComponent
        return directory.whileOpen { Self.unlinking(name, in: $0, matching: identity) } ?? .failed
    }

    /// Take away a file a DEAD dispatch left behind, from the durable claim its
    /// record carries.
    ///
    /// The same rule as `relinquish` with the one thing this process cannot
    /// have: no run of cowork can reopen another's descriptor, so the directory
    /// is opened by name here. The identity check is what still makes the
    /// removal cowork's own file rather than whatever now sits at the name.
    static func reclaiming(path: String, identity: FileIdentity) -> Cleanup {
        let file = URL(fileURLWithPath: path)
        let directory = open(file.deletingLastPathComponent().path,
                             O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard directory >= 0 else { return errno == ENOENT ? .alreadyAbsent : .failed }
        defer { close(directory) }
        // The enclosure a dead dispatch left behind is still sealed against
        // writing; the run that reclaims it has to give itself the write bit
        // back, exactly as the owning run does.
        _ = fchmod(directory, 0o700)
        return unlinking(file.lastPathComponent, in: directory, matching: identity)
    }

    // MARK: -

    /// Unlink the file cowork created, and NOTHING else that may now answer to
    /// its name.
    ///
    /// Everything here goes through the held directory descriptor rather than
    /// through the pathname: `fstatat` and `unlinkat` resolve one component
    /// inside a directory this process has held since the claim, so nothing
    /// above the file can be swapped for somewhere else between the two.
    ///
    /// **What that does not buy, said plainly.** macOS has no `funlinkat`, so
    /// there is no way to name an INODE in a removal — the identity is compared
    /// and then one component is unlinked, and those are two syscalls. A worker
    /// that replaced the name in the instant between them would have its
    /// replacement removed. The reachable half of the hazard is closed: a file a
    /// worker replaced at any other moment is left strictly alone, and the
    /// settlement says `already_absent` rather than claiming a removal it did
    /// not perform.
    static func unlinking(_ name: String, in directory: Int32,
                          matching identity: FileIdentity) -> Cleanup {
        var attributes = stat()
        guard fstatat(directory, name, &attributes, AT_SYMLINK_NOFOLLOW) == 0 else {
            // Gone is not an error. Calling it one would put a false red in a
            // record a caller branches on — a worker tidying a temporary file it
            // was handed is ordinary.
            return errno == ENOENT ? .alreadyAbsent : .failed
        }
        // A pathname that now names something else is not cowork's to remove.
        // Blind removal here would be a deletion primitive pointed at whatever
        // the worker chose to put there.
        guard Self.identity(of: attributes) == identity else { return .alreadyAbsent }
        guard unlinkat(directory, name, 0) == 0 else {
            return errno == ENOENT ? .alreadyAbsent : .failed
        }
        return .removed
    }

    static func identity(of attributes: stat) -> FileIdentity {
        FileIdentity(device: UInt64(UInt32(bitPattern: attributes.st_dev)),
                     inode: UInt64(attributes.st_ino))
    }

    /// The last error, in words. Read once and immediately: `errno` is the most
    /// perishable value in the process.
    static func reason() -> String {
        String(cString: strerror(errno))
    }
}
