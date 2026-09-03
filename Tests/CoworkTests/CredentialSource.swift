import Foundation

// The staging every credential-file journey shares: a station whose
// configuration sits somewhere cowork can walk to, a `.env` beside it that the
// journey controls byte for byte, and the vocabulary this RED set fixes for the
// five outcomes.
//
// Its own file rather than lines inside `JourneyStage`, on the rule the loop
// already keeps: the shared harness files belong to nobody, and a slice that
// edits one makes every other slice's journeys depend on its timing.

// MARK: The vocabulary this slice fixes

/// The five outcomes ADR 032 clause 14 names, as words a caller can branch on.
///
/// The ADR names the outcomes — `absent`, `unavailable`, `untrusted`,
/// `oversized`, `malformed` — and says they are ONE vocabulary throughout. It
/// does not spell how they reach a caller. These spellings are RED's, chosen in
/// this repository's own refusal grammar: `follow_up.backend_changed`,
/// `cli.standing-not-wired`, `declare.too-large` are all `<area>.<fault>`, and a
/// refusal a caller cannot branch on without parsing English is the thing
/// ADR 016 clause 4 refuses.
///
/// `absent` is included deliberately even though today's refusal says
/// "`env:NAME` is not set" in prose. Clause 14's claim is that a source fault is
/// never reported as an absent credential — and that claim is only checkable
/// when absence has a word of its own to be distinguished FROM.
enum CredentialSource {
    /// The reference names nothing: the environment does not hold it and the
    /// file either does not exist or does not define it.
    static let absent = "credential.absent"
    /// Cowork could not establish anything. An observation about the resolver,
    /// never an assertion about the file.
    static let unavailable = "credential.unavailable"
    /// A positive violation of the trust predicate, on the descriptor read.
    static let untrusted = "credential.untrusted"
    /// Past the ceiling, established by the reader.
    static let oversized = "credential.oversized"
    /// The whole-file parse refused it.
    static let malformed = "credential.malformed"

    /// Every one of them, so a test can assert that exactly one is stated.
    static let every = [absent, unavailable, untrusted, oversized, malformed]

    /// The file's name, and it is not configurable. ADR 032 clause 1.
    static let filename = ".env"

    /// 65,536 raw bytes INCLUSIVE. `Standing.ceilingBytes` already, so it is one
    /// number to remember rather than two (clause 16).
    static let ceilingBytes = 65_536

    /// A port nothing is listening on, for the rows where the dispatch must be
    /// refused before anything is contacted. A stub is the wrong fixture there:
    /// "nothing was sent" is already owned by
    /// `dispatch.endpoint.a_task_never_leaves_the_machine_without_its_credential`,
    /// and forty listeners would buy one claim twice at the price of forty `nc`
    /// processes.
    static let unreachablePort = 1

    /// The wording today's absent refusal uses. A source fault that reached a
    /// caller wearing this is exactly the false statement ADR 032 exists to
    /// stop, so every fault test asserts it is NOT here.
    static let todaysAbsentWording = "is not set"
}

// MARK: Conspicuous, inert payloads

/// The names and values these journeys plant. Every one is unmistakably this
/// slice's, and none of them is a command: the workers below are `printf` and
/// `exit`, none can create the canary, and the canary is asserted before and
/// after regardless.
enum CredentialPayload {
    /// A variable no machine sets and no fixture exports unless a test says so.
    static let reference = "COWORK_RED_SOURCE_TOKEN"
    /// A second one, for the rows that need two references at once.
    static let secondReference = "COWORK_RED_SOURCE_OTHER"

    /// What the FILE holds. Findable anywhere on the wire.
    static let fromFile = "sk-red-FILE-VALUE-032a"
    /// What the ENVIRONMENT holds, when a row sets it. Different from the file's
    /// on purpose: "which source answered" is only observable while the two
    /// values differ.
    static let fromEnvironment = "sk-red-ENVIRONMENT-VALUE-032b"
    /// A secret sitting on a line the parser will refuse. It is not yet known to
    /// be a credential, which is precisely why nothing may quote it.
    static let onAMalformedLine = "sk-red-MALFORMED-LINE-SECRET-032c"

    /// The task, which must be findable in a request log or absent from it —
    /// there is no third answer.
    static let task = "CREDENTIAL-SOURCE-032: name the smallest prime, and nothing else"

    /// What a stub endpoint answers with, when one is reached at all.
    static let answer = "CREDENTIAL-SOURCE-ANSWER-032"
}

// MARK: A station cowork walks to

extension JourneyStage {

    /// Where `.env` lives: beside the configuration, in the configuration's own
    /// directory (clause 1).
    ///
    /// Named through `root` exactly as every other journey in this repository
    /// names its station — `/var/folders/…`, which reaches the disk through the
    /// root-owned `/var` symlink. Under the corrected clause 5 that is an
    /// ORDINARY configuration location, and this slice deliberately does not
    /// step around it: a fixture that resolved the path first would be
    /// exercising a walk that does not ship.
    var credentialFile: URL {
        root.appendingPathComponent(CredentialSource.filename)
    }

    /// A station holding one endpoint provider that names a credential, and one
    /// CLI row beside it.
    ///
    /// The CLI row is not decoration: two rows here claim the file's names never
    /// reach a worker, and a station holding only an endpoint has no worker to
    /// look at.
    func credentialStation(
        port: Int,
        credential: String? = "env:\(CredentialPayload.reference)",
        configurationNamed name: String = "config.toml",
        extraRows: String = ""
    ) throws -> [String: String] {
        let configuration = root.appendingPathComponent(name)
        try """
        [cli.local]
        executable = "/bin/sh"
        args = ["-c", "printf 'a local worker ran'", "{task}"]
        task_delivery = "argv"

        [provider.omlx]
        base_url = "http://127.0.0.1:\(port)"
        kind = "openai_compatible"
        \(credential.map { "credential = \"\($0)\"" } ?? "")

        \(extraRows)
        """.write(to: configuration, atomically: true, encoding: .utf8)
        return ["COWORK_CONFIG": configuration.path,
                "COWORK_RECORDS": root.appendingPathComponent("dispatches").path]
    }

    /// A station naming TWO references, so preflight's gate can be told apart
    /// from "every reference is absent".
    ///
    /// Clause 13 runs preflight iff AT LEAST ONE loaded `env:NAME` returns
    /// absent from the launch environment. A station with one reference cannot
    /// distinguish that from "all of them", and a build reading the gate as
    /// `allSatisfy` would pass every single-reference arm.
    func twoReferenceStation(port: Int) throws -> [String: String] {
        try credentialStation(port: port, extraRows: """
        [provider.other]
        base_url = "http://127.0.0.1:\(port)"
        kind = "openai_compatible"
        credential = "env:\(CredentialPayload.secondReference)"
        """)
    }

    // MARK: Planting `.env`

    /// Write `.env` with these exact bytes and this exact mode.
    ///
    /// Bytes rather than a string, because three of the grammar's refusals are
    /// about bytes a `String` cannot hold: a NUL, invalid UTF-8, and a BOM at a
    /// particular offset.
    @discardableResult
    func plantCredentialBytes(_ bytes: Data, mode: Int = 0o600) throws -> URL {
        let file = credentialFile
        try? FileManager.default.removeItem(at: file)
        guard FileManager.default.createFile(atPath: file.path, contents: bytes,
                                             attributes: [.posixPermissions: mode]) else {
            throw CredentialStagingFault.couldNotPlant(file.path)
        }
        // Set again, deliberately: `createFile` applies the umask to the
        // attributes it is given on some volumes, and a fixture that meant 0644
        // and produced 0600 would prove the opposite of what it claims.
        try FileManager.default.setAttributes([.posixPermissions: mode],
                                              ofItemAtPath: file.path)
        return file
    }

    /// The common case: a `.env` written as text, mode 0600.
    @discardableResult
    func plantCredentialFile(_ text: String, mode: Int = 0o600) throws -> URL {
        try plantCredentialBytes(Data(text.utf8), mode: mode)
    }

    /// One line defining the reference every station names.
    @discardableResult
    func plantCredential(_ value: String = CredentialPayload.fromFile,
                         mode: Int = 0o600) throws -> URL {
        try plantCredentialFile("\(CredentialPayload.reference)=\(value)\n", mode: mode)
    }

    /// A `.env` that is a SYMLINK to a perfectly private, perfectly valid file.
    ///
    /// The target satisfies every predicate. Only the last component is a link,
    /// which is exactly the case `O_NOFOLLOW` exists for — and the case where
    /// answering `absent` would be a lie about a file that is right there.
    func plantCredentialSymlink() throws {
        let target = root.appendingPathComponent("elsewhere.env")
        guard FileManager.default.createFile(
            atPath: target.path,
            contents: Data("\(CredentialPayload.reference)=\(CredentialPayload.fromFile)\n".utf8),
            attributes: [.posixPermissions: 0o600]) else {
            throw CredentialStagingFault.couldNotPlant(target.path)
        }
        try? FileManager.default.removeItem(at: credentialFile)
        try FileManager.default.createSymbolicLink(at: credentialFile,
                                                   withDestinationURL: target)
    }

    /// A `.env` that is a NAMED PIPE at mode 0600.
    ///
    /// It passes a mode test and it is not a file. A reader that opened it
    /// blocking would wait for a writer that is never coming, and the credential
    /// path would be wedged for the life of the process.
    func plantCredentialFIFO() throws {
        try? FileManager.default.removeItem(at: credentialFile)
        guard mkfifo(credentialFile.path, 0o600) == 0 else {
            throw CredentialStagingFault.couldNotPlant(credentialFile.path)
        }
    }

    /// `.env` and the configuration as two hard links to ONE inode.
    ///
    /// Two non-symlink basenames, every predicate satisfied, and one set of
    /// bytes expected to be valid TOML at start-up and valid credential grammar
    /// at resolution. A basename check cannot see it.
    ///
    /// **Mode 0600 first, and it is what makes the arm about identity.** The
    /// trust predicate refuses a group- or world-reachable secret BEFORE it
    /// compares identities, and the configuration is written at the default
    /// 0644 — so the shared inode was being refused for its permissions and the
    /// identity check was never reached at all. Both refusals are spelled
    /// `untrusted`, so the arm passed either way and could not tell a build that
    /// compares identities from one that does not. Measured 2026-08-13: adding
    /// one to the credential file's inode left the journey green.
    ///
    /// At 0600 the object satisfies every earlier gate, and object identity is
    /// the only thing left that can refuse it.
    func plantCredentialHardLinkedToConfiguration(
        _ environment: [String: String]
    ) throws {
        let configuration = environment["COWORK_CONFIG"] ?? ""
        try FileManager.default.setAttributes([.posixPermissions: 0o600],
                                              ofItemAtPath: configuration)
        try? FileManager.default.removeItem(at: credentialFile)
        try FileManager.default.linkItem(atPath: configuration,
                                         toPath: credentialFile.path)
    }

    /// A `.env` the EFFECTIVE UID DOES NOT OWN, staged without root.
    ///
    /// A hard link to a root-owned file already on the machine. macOS applies no
    /// protected-hardlinks restriction, so an unprivileged account can link a
    /// file it cannot read into a directory it owns — which gives a `.env`
    /// satisfying every clause of the trust predicate EXCEPT effective-UID
    /// ownership. That is the discriminator, and it is sharp in both directions:
    /// a build that checks ownership answers `untrusted`, and a build that
    /// skipped it reaches a read it has no permission for and answers
    /// `unavailable`.
    ///
    /// `/etc/openldap/DB_CONFIG.example` deliberately: root-owned, mode 0600,
    /// 845 bytes, a shipped EXAMPLE file with nothing sensitive in it. Never a
    /// key file and never `/etc/master.passwd` — a fixture that pointed cowork
    /// at real credentials would be a worse idea than the bug it is testing for.
    func plantCredentialOwnedByAnotherAccount() throws {
        let source = "/etc/openldap/DB_CONFIG.example"
        var facts = stat()
        guard lstat(source, &facts) == 0, facts.st_uid != geteuid() else {
            throw CredentialStagingFault.cannotStageForeignOwnership(
                "\(source) is missing or is owned by this account on this machine")
        }
        try? FileManager.default.removeItem(at: credentialFile)
        guard link(source, credentialFile.path) == 0 else {
            throw CredentialStagingFault.cannotStageForeignOwnership(
                "link(2) from \(source) refused with errno \(errno) — this machine restricts "
                + "hard links to files the caller does not own, so ownership cannot be staged "
                + "here without root")
        }
    }

    /// Add one ACL entry to any path, exactly as `chmod +a` writes it.
    ///
    /// Clause 6 covers EVERY object in the walk, the configuration directory,
    /// the configuration file and the credential file — so the entry has to be
    /// stageable on all four rather than only on `.env`.
    func giveTheACL(_ entry: String, to path: String) throws {
        guard !commandOutput("/bin/chmod", ["+a", entry, path]).failed else {
            throw CredentialStagingFault.couldNotSetACL(entry)
        }
    }

    /// Add one ACL entry to `.env`, exactly as `chmod +a` writes it.
    ///
    /// `chmod` rather than an ACL API, because the entry a journey needs to
    /// stage is the entry a user's machine actually carries — and the measured
    /// default, `group:everyone deny delete`, is written this way.
    func giveCredentialFileTheACL(_ entry: String) throws {
        guard !commandOutput("/bin/chmod", ["+a", entry, credentialFile.path]).failed else {
            throw CredentialStagingFault.couldNotSetACL(entry)
        }
    }

    /// Take `.env` away entirely.
    func removeCredentialFile() {
        try? FileManager.default.removeItem(at: credentialFile)
    }

    /// The mode of the stage's own directory — the one `.env` is opened
    /// relative to.
    func setDirectoryMode(_ mode: Int) throws {
        try FileManager.default.setAttributes([.posixPermissions: mode],
                                              ofItemAtPath: root.path)
    }

    /// The mode of the configuration file itself.
    func setConfigurationMode(_ mode: Int, _ environment: [String: String]) throws {
        try FileManager.default.setAttributes([.posixPermissions: mode],
                                              ofItemAtPath: environment["COWORK_CONFIG"] ?? "")
    }
}

enum CredentialStagingFault: Error, CustomStringConvertible {
    case couldNotPlant(String)
    case couldNotSetACL(String)
    /// The one staging that can be unavailable on a given machine. It is its own
    /// case so a journey can say "this arm could not run HERE, and why" rather
    /// than reporting an obscure failure that reads like a defect in cowork.
    case cannotStageForeignOwnership(String)

    var description: String {
        switch self {
        case let .couldNotPlant(path): "a journey could not plant \(path)"
        case let .couldNotSetACL(entry): "a journey could not set the ACL entry `\(entry)`"
        case let .cannotStageForeignOwnership(why):
            "NOT RUN, and not a failure of cowork: \(why)"
        }
    }
}

/// One command's output and whether it worked.
///
/// A helper of this slice's own, because the one in `StubEndpoint` is private
/// and that file belongs to nobody.
@discardableResult
func commandOutput(_ path: String, _ arguments: [String]) -> (text: String, failed: Bool) {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: path)
    task.arguments = arguments
    let pipe = Pipe()
    task.standardOutput = pipe
    task.standardError = pipe
    guard (try? task.run()) != nil else { return ("", true) }
    let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    return (String(decoding: bytes, as: UTF8.self), task.terminationStatus != 0)
}

// MARK: Files of an exact size

extension Data {
    /// Exactly `bytes` raw bytes, defining one resolvable assignment and padded
    /// with a comment.
    ///
    /// EXACT, and the tests assert the count before they assert anything about
    /// cowork: a ceiling row whose fixture is 65,535 bytes long proves the
    /// ceiling is somewhere, not where.
    static func credentialFile(ofExactly bytes: Int,
                               defining name: String = CredentialPayload.reference,
                               as value: String = CredentialPayload.fromFile) -> Data {
        let assignment = "\(name)=\(value)\n"
        let remaining = bytes - assignment.utf8.count
        // `#`, then filler, then the newline that ends the comment line.
        let comment = "#" + String(repeating: "x", count: Swift.max(0, remaining - 2)) + "\n"
        return Data((assignment + comment).utf8)
    }
}

// MARK: A `.env` with exactly one thing wrong with it

/// Every way a credential file can fail, staged one at a time, with the ONE
/// outcome ADR 032's ordered partition gives it.
///
/// Parameterised rather than written out eleven times, and each case isolates a
/// single violation: the mode cases differ from a trusted `0600` by one bit, and
/// the ACL case does not differ in mode at all. A fixture that staged two faults
/// at once could not tell an implementation that checks the wrong one.
enum StagedFault: String, CaseIterable, Sendable {
    /// One bit for another party. 0600 is trusted; this is 0600 plus group read.
    case groupReadable
    /// The same question for the rest of the world.
    case worldReadable
    /// And with a mutation bit rather than a read one.
    case groupWritable
    /// Owner EXECUTE, which the predicate forbids while permitting owner write:
    /// `0400` and `0600` are trusted and `0700` is not (clause 11).
    case ownerExecutable
    /// Mode 0600 and one extended ACL entry that GRANTS a right to another
    /// party. The mode is identical to a trusted file, so nothing but ACL
    /// inspection can see it (clause 6).
    case aclGrantingAnother
    /// Mode 0000. **The acquisition itself fails, and that is a different claim
    /// from the file being untrustworthy** — step 1 of the ordered partition
    /// answers before the trust predicate is ever evaluated, and `unavailable`
    /// is an observation about the resolver rather than an assertion about the
    /// file (clause 14).
    case unopenable
    /// A symlink to a perfectly private, perfectly valid file. `O_NOFOLLOW`
    /// refuses the final component, and the answer is UNTRUSTED rather than
    /// absent: the file is right there.
    case aSymlink
    /// A named pipe at mode 0600. It passes a mode test and blocks the
    /// credential path for ever if it is opened without `O_NONBLOCK`.
    case aNamedPipe
    /// A directory called `.env`. Not a regular file.
    case aDirectory
    /// One byte past the ceiling, and otherwise perfect.
    case oversized
    /// Trusted, in size, and holding a line that is neither comment, blank nor
    /// assignment.
    case malformed

    /// The one word this observation must come back with.
    var outcome: String {
        switch self {
        case .groupReadable, .worldReadable, .groupWritable, .ownerExecutable,
             .aclGrantingAnother, .aSymlink, .aNamedPipe, .aDirectory:
            CredentialSource.untrusted
        case .unopenable:
            CredentialSource.unavailable
        case .oversized:
            CredentialSource.oversized
        case .malformed:
            CredentialSource.malformed
        }
    }

    /// What a reader of a failure needs to know about this staging.
    var staged: String {
        switch self {
        case .groupReadable: "mode 0640 — one read bit for the group"
        case .worldReadable: "mode 0604 — one read bit for everybody"
        case .groupWritable: "mode 0620 — a mutation bit for the group"
        case .ownerExecutable: "mode 0700 — owner execute, which the predicate forbids"
        case .aclGrantingAnother: "mode 0600 with `group:everyone allow read`"
        case .unopenable: "mode 0000 — nothing can open it, not even its owner"
        case .aSymlink: "a symlink to a private, valid, mode-0600 file"
        case .aNamedPipe: "a named pipe at mode 0600"
        case .aDirectory: "a directory named `.env`"
        case .oversized: "\(CredentialSource.ceilingBytes + 1) raw bytes"
        case .malformed: "a line that is neither comment, blank nor assignment"
        }
    }

    func stage(_ stage: JourneyStage) throws {
        switch self {
        case .groupReadable: try stage.plantCredential(mode: 0o640)
        case .worldReadable: try stage.plantCredential(mode: 0o604)
        case .groupWritable: try stage.plantCredential(mode: 0o620)
        case .ownerExecutable: try stage.plantCredential(mode: 0o700)
        case .aclGrantingAnother:
            try stage.plantCredential(mode: 0o600)
            try stage.giveCredentialFileTheACL("group:everyone allow read")
        case .unopenable: try stage.plantCredential(mode: 0o000)
        case .aSymlink: try stage.plantCredentialSymlink()
        case .aNamedPipe: try stage.plantCredentialFIFO()
        case .aDirectory:
            stage.removeCredentialFile()
            try FileManager.default.createDirectory(
                at: stage.credentialFile, withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700])
        case .oversized:
            try stage.plantCredentialBytes(
                .credentialFile(ofExactly: CredentialSource.ceilingBytes + 1))
        case .malformed:
            try stage.plantCredentialFile("""
            \(CredentialPayload.reference)=\(CredentialPayload.fromFile)
            a line that is neither comment, blank nor assignment
            """)
        }
    }
}

// MARK: Driving one resolution

/// One endpoint dispatch against a station, with `.env` already in place.
///
/// Used by every row whose file is VALID: a file with nothing wrong with it
/// passes start-up preflight, so it can be planted before cowork is launched and
/// the same journey covers preflight's happy path for free.
func credentialDispatch(in environment: [String: String],
                        backend: String = "omlx/qwen",
                        waitingSeconds: Int = 20) throws -> (reply: [String: Any],
                                                             status: String) {
    let replies = try converse([
        { _ in .initialize },
        { _ in .initialized },
        { _ in .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": CredentialPayload.task,
                                         "backend": backend, "workspace": NSNull()]) },
        { replies in .call(id: 3, "dispatch_wait", ["id": identifier(replies[2]),
                                           "timeout_seconds": waitingSeconds]) },
    ], environment: environment)
    let reply = replies[2] ?? [:]
    return (reply, reply.isError ? "" : (replies[3]?.text ?? ""))
}

/// One endpoint dispatch against a station whose `.env` appears only AFTER
/// cowork is already serving.
///
/// **Every fault row needs this shape and it is not a trick.** A file that is
/// untrusted, oversized or malformed at start-up is a file start-up preflight
/// refuses to serve on (clause 13), so the only way to observe what RESOLUTION
/// says about it is to let cowork start without it. Clause 12 makes that a
/// supported case rather than a contrivance: "a file that did not exist at
/// start-up and appears later is governed exactly like any other", because
/// authority lives at resolution and the start-up check grants nothing.
func credentialDispatchAfterPlanting(
    _ plant: @escaping () throws -> Void,
    in environment: [String: String],
    backend: String = "omlx/qwen"
) throws -> (reply: [String: Any], planting: Error?) {
    var trouble: Error?
    let replies = try converse([
        { _ in .initialize },
        { _ in .initialized },
        { _ in
            // Planted between the handshake and the call, so cowork is
            // demonstrably serving before the file exists.
            do { try plant() } catch { trouble = error }
            return .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": CredentialPayload.task,
                                             "backend": backend, "workspace": NSNull()])
        },
    ], environment: environment)
    return (replies[2] ?? [:], trouble)
}

/// Whether a client could open a session against this station at all.
///
/// `nil` when cowork refused before serving anything — which is what a start-up
/// preflight refusal looks like from the outside, exactly as
/// `ABrokenFileIsRefusedJourney` reads a configuration refusal. What the refusal
/// SAYS travels on standard error, which the shared client discards, so this
/// tells apart "served" from "refused" and nothing finer.
func handshakeAnswered(in environment: [String: String]) throws -> Bool {
    try ask([.initialize], environment: environment)[1] != nil
}

// MARK: Reading a refusal

/// Which of the five outcome words a refusal states, if any.
///
/// EXACTLY ONE is the contract (clause 14: "every observation has exactly one
/// answer"), so this answers the whole set found rather than the first — a
/// refusal naming two is a partition that is not one, and a test that stopped at
/// the first would never see it.
func outcomesNamed(in refusal: String) -> [String] {
    CredentialSource.every.filter { refusal.contains($0) }
}

/// The credential file's own path, as a refusal should carry it (clause 19: the
/// path, the line NUMBER, and the structural fault — never the line).
func namesTheCredentialFile(_ refusal: String, _ stage: JourneyStage) -> Bool {
    refusal.contains(stage.credentialFile.path)
}
