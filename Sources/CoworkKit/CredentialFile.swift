import Darwin
import Foundation

/// The credential file beside the configuration — `~/.cowork/.env` for the
/// default installation — read through the directory descriptor the walk pinned.
///
/// ADR 032. A `credential = "env:NVIDIA_API_KEY"` pointer used to resolve only
/// from the environment cowork happened to be launched with, so whether a key
/// worked depended on who started the server. This is the launcher-independent
/// FALLBACK: when the process environment supplies no non-empty value, a key
/// sitting beside the configuration answers however cowork was started.
///
/// ```
///   THE FILE, at EVERY resolution, through the pinned directory descriptor
///     openat(dir, ".env", O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
///     effective UID owns it · a REGULAR file · owner read REQUIRED · owner
///     execute FORBIDDEN · no group or other bit at all · no ACL entry
///     granting another party a right · not the configuration's own inode
///
///   SO 0400 AND 0600 ARE TRUSTED AND 0700 IS NOT. Owner write is permitted:
///   both the read-only file a careful user writes and the 0600 file every
///   tool creates have to work.
///
///   SIZE IS NOT PART OF TRUST. Trust covers identity, type, ownership,
///   permissions, ACL and links; size and grammar are ADMISSIBILITY, and they
///   are evaluated after it.
/// ```
///
/// **The predicate establishes present state and makes no claim about
/// history** (clause 12). Measured on macOS on 2026-08-08: a writable
/// descriptor opened before `chmod 0600` goes on writing after it, while
/// `fstat` on cowork's own descriptor reports `0600` throughout. So an exposed
/// file is recovered by replacing the INODE and never by `chmod`, an exposed
/// directory by replacing it AND RESTARTING, and atomic replacement of `.env`
/// is a precondition on writers rather than a cowork guarantee — cowork is a
/// reader with no mechanism to make an editor behave.
public struct CredentialFile: Credentials {
    /// The file's name, and it is not configurable (clause 1). A sibling `env`,
    /// `.envrc` or `.env.local` is somebody else's convention — direnv's, a
    /// shell's, a bundler's — and reading one would widen the trust boundary to
    /// files this design never inspected, silently, on machines that already
    /// have them.
    public static let filename = ".env"

    /// 65,536 raw bytes INCLUSIVE — `StandingProse.ceilingBytes` already, so it
    /// is one number to remember rather than two (clause 16). A BOM, a CR and a
    /// newline all count, because they are what consumes the I/O.
    public static var ceilingBytes: Int { StandingProse.ceilingBytes }

    /// The directory the configuration was found in, held open for the process
    /// lifetime. `.env` is reached through it and never by pathname:
    /// `O_NOFOLLOW` protects the last path component, while directory write
    /// authority decides which inode the name `.env` denotes.
    private let directory: Int32
    /// What to call the file in a diagnostic. Never used to open it.
    private let path: String
    /// The configuration file's own object identity, so a successfully opened
    /// `.env` that turns out to BE it is refused before parsing (clause 9).
    private let configuration: FileIdentity

    public init(besides source: ConfigurationSource) {
        directory = source.directory
        path = (source.directoryPath as NSString).appendingPathComponent(Self.filename)
        configuration = source.identity
    }

    /// The value this reference names, absence, or why neither could be
    /// established.
    ///
    /// Read at the last responsible moment and never held for the process
    /// lifetime (clause 15, and ADR 006 clause 3): a build that cached the
    /// parsed file goes on authorising against a key its user has already
    /// rotated away.
    public func value(of reference: CredentialReference) throws(CredentialFault) -> String? {
        guard let defined = try load() else { return nil }
        // Step 7 of the ordered partition: the answer is the REQUESTED NAME's
        // value. A file's first assignment is not an answer to a question about
        // a different name.
        guard let value = defined[reference.name], !value.isEmpty else { return nil }
        return value
    }

    /// Preflight: could this file answer at all?
    ///
    /// Clause 13. It exists so an operator learns at start-up rather than hours
    /// into a run, and a fault stops cowork serving rather than being noted and
    /// served around — the treatment ADR 005 clause 2 gives a configuration
    /// cowork cannot read. **It grants nothing**: permissions are established
    /// again at every resolution, and a start-up check that authorised anything
    /// would be a check that expired silently.
    public func establish() throws(CredentialFault) {
        _ = try load()
    }

    /// The ordered partition, in order, so that every observation has exactly
    /// one answer (clause 14). `nil` is absence — the entry is not there.
    private func load() throws(CredentialFault) -> [String: String]? {
        // 0 · RE-ESTABLISH THE PINNED DIRECTORY'S TRUST. Round five, finding 2:
        // the design required this check and then left it out of the exhaustive
        // order, which is how a required step becomes an optional one. It
        // catches the careless case; clause 12 says plainly that it cannot
        // catch the deliberate one.
        var here = stat()
        guard fstat(directory, &here) == 0 else {
            throw .unavailable("the configuration directory could not be inspected: "
                + ConfigurationSource.complaint())
        }
        guard (here.st_mode & S_IFMT) == S_IFDIR, here.st_uid == geteuid(),
              here.st_mode & S_IRUSR != 0, here.st_mode & S_IXUSR != 0,
              here.st_mode & (S_IWGRP | S_IWOTH) == 0
        else {
            throw .untrusted("""
            the directory holding \(path) is one another party can create, rename and delete \
            entries in, so nothing about which inode that name denotes has been established
            """)
        }
        switch GrantingACL.on(directory) {
        case .confersNothing:
            break
        case .grantsAnother:
            throw .untrusted("""
            the directory holding \(path) carries an extended ACL entry granting another party \
            a right
            """)
        case let .uninspectable(why):
            throw .unavailable("""
            the extended ACL of the directory holding \(path) could not be inspected: \
            \(String(cString: strerror(why)))
            """)
        }

        // 1 · ACQUIRE THE ENTRY, through the pinned directory. `O_NONBLOCK` is
        // load-bearing: a FIFO at mode 0600 passes every mode test there is,
        // and opened blocking it waits for a writer that is never coming — a
        // hang no caller can tell from a slow provider.
        let file = openat(directory, Self.filename,
                          O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else {
            let refused = errno
            switch refused {
            case ENOENT:
                // Absence, and absence is not a fault.
                return nil
            case ELOOP, EMLINK:
                throw .untrusted("""
                \(path) is a symlink, and the file it names is not the file cowork was told to \
                read — the final component is where `O_NOFOLLOW` still answers
                """)
            default:
                // A FILE COWORK CANNOT OPEN AT ALL ANSWERS `unavailable`, AND
                // NEVER `untrusted` (clause 14). What has been established here
                // is that the object could not be acquired — nothing whatever
                // about the object. Reaching for a path-level `stat` to say
                // something stronger, that it is owned by somebody else say,
                // would reintroduce exactly the race clause 7 exists to remove
                // and would make one clause of a descriptor-established
                // predicate a quiet exception. Ownership stays where the rest of
                // trust lives: on the descriptor the bytes come from, below.
                //
                // THE COST IS NAMED RATHER THAN HIDDEN. On a single-account
                // machine ownership cannot be isolated by any fixture: anything
                // cowork does not own AND can open necessarily carries a group
                // or other bit, which makes it untrusted for a different reason.
                // That is a coverage gap, and a named gap beats a workaround
                // that weakens the mechanism.
                throw .unavailable("\(path) could not be opened: "
                    + String(cString: strerror(refused)))
            }
        }
        defer { close(file) }

        // 2 · METADATA, on the descriptor the bytes come from. A pathname
        // checked is not the object read.
        var facts = stat()
        guard fstat(file, &facts) == 0 else {
            throw .unavailable("\(path) could not be inspected: "
                + ConfigurationSource.complaint())
        }

        // 3 · THE TRUST PREDICATE. Any number of violations is ONE answer.
        try trust(facts, on: file)

        // 4 · SIZE. An early read-avoidance check and never an early outcome
        // (round four, finding 5): a large `st_size` may not win the answer
        // until every trust check, ACL INSPECTION INCLUDED, has passed — which
        // is why it is asked here and not before.
        if facts.st_size > Self.ceilingBytes {
            throw .oversized("\(path) is past the \(Self.ceilingBytes)-byte ceiling")
        }

        // 5 · THE BOUNDED READ, which is what actually enforces the ceiling: an
        // inode can grow after it is measured, so the reader takes at most one
        // byte beyond and fails the moment that byte exists.
        guard let read = Self.read(file, upTo: Self.ceilingBytes) else {
            throw .unavailable("\(path) could not be read: " + ConfigurationSource.complaint())
        }
        guard !read.past else {
            throw .oversized("\(path) is past the \(Self.ceilingBytes)-byte ceiling")
        }

        // 6 · PARSE THE WHOLE FILE, before step 7 answers anything.
        return try CredentialGrammar.parse(read.bytes, at: path)
    }

    /// Clause 11's exact predicate, established on the descriptor that is read.
    private func trust(_ facts: stat, on descriptor: Int32) throws(CredentialFault) {
        guard (facts.st_mode & S_IFMT) == S_IFREG else {
            throw .untrusted("\(path) is not a regular file")
        }
        guard facts.st_uid == geteuid() else {
            throw .untrusted("""
            \(path) is owned by uid \(facts.st_uid) rather than by the account cowork runs as
            """)
        }
        guard facts.st_mode & S_IRUSR != 0 else {
            throw .untrusted("\(path) is not readable by its owner")
        }
        guard facts.st_mode & S_IXUSR == 0 else {
            throw .untrusted("""
            \(path) is executable by its owner, at mode \
            0\(String(facts.st_mode & 0o7777, radix: 8))
            """)
        }
        guard facts.st_mode & 0o077 == 0 else {
            throw .untrusted("""
            \(path) is reachable by another party at mode \
            0\(String(facts.st_mode & 0o7777, radix: 8)) — this object holds the secret rather \
            than merely naming it, so it is held stricter than the directory around it
            """)
        }
        switch GrantingACL.on(descriptor) {
        case .confersNothing:
            break
        case .grantsAnother:
            throw .untrusted("""
            \(path) carries an extended ACL entry granting another party a right. A deny entry \
            removes authority rather than conferring it and is permitted; this one confers
            """)
        case let .uninspectable(why):
            throw .unavailable("\(path): its extended ACL could not be inspected: "
                + String(cString: strerror(why)))
        }
        // Clause 9, and it is checked BEFORE parsing on purpose: two hard links
        // give one inode two non-symlink basenames, so a basename that is not
        // `.env` establishes nothing. A build that reached the parser would
        // answer about grammar, when what is wrong is that these were never two
        // objects.
        let identity = FileIdentity(device: UInt64(bitPattern: Int64(facts.st_dev)),
                                    inode: facts.st_ino)
        guard identity != configuration else {
            throw .untrusted("""
            \(path) and the configuration are one object reached under two names, so the \
            separation their basenames suggest was never established
            """)
        }
    }

    /// At most `ceiling` + 1 bytes, and whether that extra byte existed.
    private static func read(_ descriptor: Int32, upTo ceiling: Int) -> (bytes: [UInt8],
                                                                         past: Bool)? {
        var bytes: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while bytes.count <= ceiling {
            let wanted = Swift.min(chunk.count, ceiling + 1 - bytes.count)
            let taken = chunk.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress, wanted)
            }
            if taken < 0 {
                if errno == EINTR { continue }
                return nil
            }
            guard taken > 0 else { return (bytes, false) }
            bytes.append(contentsOf: chunk[0..<taken])
        }
        return (bytes, true)
    }
}

/// The credential file's grammar, as the ordered pipeline clause 17 specifies.
///
/// It is specified as STEPS because the transforms do not commute:
/// trim-then-unquote and unquote-then-trim disagree about `TOKEN = " abc " `,
/// and only one of them keeps the user's secret intact.
///
/// ```
///    1  enforce the raw byte cap                 the reader's, above
///    2  refuse any NUL byte
///    3  validate UTF-8
///    4  strip a BOM, at byte offset 0 ONLY
///    5  split on LF; strip at most one terminal CR per line
///    6  first non-layout byte `#` is a comment; only layout is blank.
///       LAYOUT IS ASCII SPACE AND TAB, nothing else — a Unicode-aware trim
///       would eat credential bytes
///    7  after optional leading layout, `export` plus at least one space or
///       tab is stripped
///    8  split on the FIRST `=`
///    9  trim layout around the name, and around the STILL-QUOTED value
///   10  validate the name against the shared validator
///   11  a value of AT LEAST TWO BYTES whose first and last byte are the same
///       quote — ASCII `"` or `'`, those two and no others — loses exactly
///       that one pair, and the interior is NOT trimmed again
///   12  a value carrying CR or LF is MALFORMED — measured: `setValue`
///       silently discards such an assignment and leaves the previous header,
///       so the value could never be transmitted and proceeding would send
///       something other than what the user configured
///   13  an empty value after all of this is ABSENCE
/// ```
///
/// **And it is transactional over the whole file.** Round three, finding 7: a
/// per-line pipeline with no commit rule lets a streaming implementation return
/// `KEY=good` from line one and never see the broken line two, while a
/// whole-file implementation refuses — both obeying the same prose. Every line
/// is validated and the duplicate-name invariant checked across all of them
/// before any value is returned, and the seen-name set is maintained right after
/// name validation and BEFORE empty-value collapse, so `KEY=` followed by
/// `KEY=good` is a duplicate rather than one assignment quietly disappearing.
///
/// **There is no comment syntax after a value and no interpolation syntax at
/// all** (clause 18). Every byte after the first `=` is value data, `#`, `$`,
/// `{` and `}` included. Nothing is expanded and nothing is stripped: a rule a
/// parser has no fact by which to enforce is not a rule.
enum CredentialGrammar {
    private static let space: UInt8 = 0x20
    private static let tab: UInt8 = 0x09
    private static let newline: UInt8 = 0x0A
    private static let carriageReturn: UInt8 = 0x0D
    private static let hash: UInt8 = 0x23
    private static let equals: UInt8 = 0x3D
    private static let doubleQuote: UInt8 = 0x22
    private static let singleQuote: UInt8 = 0x27
    private static let export: [UInt8] = Array("export".utf8)

    static func parse(_ bytes: [UInt8], at path: String) throws(CredentialFault) -> [String: String] {
        // 2 · A NUL byte, before anything is decoded or split.
        if let found = bytes.firstIndex(of: 0x00) {
            throw .malformed(fault("a NUL byte", at: path,
                                   line: number(of: found, in: bytes)))
        }

        // 4 · A BOM is stripped at byte offset ZERO and nowhere else. One
        // anywhere later is part of whatever it sits in, and a name is where
        // that gets noticed.
        var body = bytes[...]
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
            body = bytes[3...]
        }

        var defined: [String: String] = [:]
        var seen: Set<String> = []
        var number = 0

        // 5 · Split on LF. A value ends at the newline: there is no
        // continuation syntax, so the next line stands or falls on its own.
        for raw in body.split(separator: newline, omittingEmptySubsequences: false) {
            number += 1
            // At most ONE terminal CR, so the second of two is value.
            var line = raw
            if line.last == carriageReturn { line = line.dropLast() }

            // 3 · UTF-8, per line so the fault carries a line number.
            guard text(line) != nil else {
                throw .malformed(fault("bytes that are not UTF-8", at: path, line: number))
            }

            // 6 · Comment and blank, classified with ASCII space and tab as the
            // only layout bytes.
            guard let opening = line.firstIndex(where: { !isLayout($0) }) else { continue }
            guard line[opening] != hash else { continue }

            // 7 · An optional `export` prefix.
            var rest = line[opening...]
            if rest.count > export.count, rest.prefix(export.count).elementsEqual(export) {
                let after = rest.index(rest.startIndex, offsetBy: export.count)
                if isLayout(rest[after]) { rest = rest[rest.index(after: after)...] }
            }

            // 8 · The FIRST `=` splits. A line with none is neither comment,
            // blank nor assignment — a typo, and typos in this file are refused
            // rather than skipped.
            guard let split = rest.firstIndex(of: equals) else {
                throw .malformed(fault(
                    "a line that is neither a comment, a blank line nor an assignment",
                    at: path, line: number))
            }

            // 9 · Layout around the name, and around the STILL-QUOTED value.
            let named = trimmed(rest[..<split])
            var value = trimmed(rest[rest.index(after: split)...])

            // 10 · The shared validator, and the fault never repeats the name:
            // a name that has not validated is an arbitrary run of bytes out of
            // a file cowork will not quote (clause 19).
            guard let name = text(named), CredentialReference.isAName(name) else {
                throw .malformed(fault("""
                a name that is not [A-Za-z_][A-Za-z0-9_]* within \
                \(CredentialReference.nameCeiling) characters
                """, at: path, line: number))
            }

            // 11 · The seen-name set, maintained HERE — after name validation
            // and before empty-value collapse.
            guard seen.insert(name).inserted else {
                throw .malformed(fault("a name this file already assigns", at: path, line: number))
            }

            // 12 · One matching quote pair, at two bytes or more. `TOKEN="` has
            // a first byte and a last byte that are the same byte and no pair
            // between them, so it is the one-character secret `"`; `TOKEN=""`
            // is empty and therefore absent.
            if value.count >= 2, let opened = value.first, opened == value.last,
               opened == doubleQuote || opened == singleQuote {
                value = value.dropFirst().dropLast()
            }

            // 13 · A VALUE CARRYING CR OR LF IS MALFORMED, and this one is
            // measured rather than assumed. `URLRequest.setValue` does not fail
            // on either byte — it silently DISCARDS the assignment and leaves
            // whatever header was there before:
            //
            //     setValue("Bearer abc \t")  → stored: "Bearer abc \t"
            //     setValue("Bearer a\rb")    → stored: "Bearer abc \t"
            //     setValue("Bearer a\nb")    → stored: "Bearer abc \t"
            //
            // So a credential carrying either can never be transmitted, and a
            // build that resolved one and proceeded would send something other
            // than what the user configured, silently — the silent degradation
            // ADR 016 clause 4 forbids, arriving through a byte nobody looked
            // at. Refused HERE, in the parser, before anything is sent.
            //
            // LF cannot reach this point today, because step 5 splits on it.
            // Checked anyway: the rule is about what a value may contain, and a
            // later change to how lines are cut must not quietly reopen it.
            guard !value.contains(where: { $0 == carriageReturn || $0 == newline }) else {
                throw .malformed(fault("""
                a value carrying a carriage return or line feed, which no HTTP header can \
                transmit and which this platform discards without saying so
                """, at: path, line: number))
            }
            guard let secret = text(value) else {
                throw .malformed(fault("bytes that are not UTF-8", at: path, line: number))
            }
            // Stored even when empty. Emptiness is ABSENCE at lookup, matching
            // what an empty exported variable already means, and collapsing it
            // here would lose the duplicate it participates in.
            defined[name] = secret
        }
        return defined
    }

    /// The path, the line NUMBER and the structural fault. Never the line,
    /// never a candidate value, and a name only once it has validated —
    /// ADR 006 clause 7 redacts KNOWN credential bytes, and bytes on a
    /// malformed line are not yet known to be a credential.
    private static func fault(_ structural: String, at path: String, line: Int) -> String {
        "\(path) line \(line): \(structural)"
    }

    /// These bytes as text, or nothing when they are not UTF-8.
    ///
    /// **`String(bytes:encoding:.utf8)` cannot be used here and the reason is a
    /// bug this caught.** Foundation's decoder STRIPS a leading BOM, so
    /// `\u{FEFF}OTHER=x` arrived at the validator spelt `OTHER`, validated, and
    /// a byte-order mark at a non-zero offset was accepted as an assignment —
    /// step 4 says a BOM is stripped at offset ZERO and nowhere else, and this
    /// is the same "a Unicode-aware transform eats credential bytes" hazard
    /// clause 17 names about trimming, wearing the decoder's clothes.
    ///
    /// So: decode without interpretation, and establish validity by requiring
    /// the decoding to round-trip. Invalid input decodes to a replacement
    /// character, which re-encodes to different bytes.
    private static func text(_ bytes: some Collection<UInt8>) -> String? {
        let decoded = String(decoding: bytes, as: UTF8.self)
        guard decoded.utf8.elementsEqual(bytes) else { return nil }
        return decoded
    }

    private static func number(of index: Int, in bytes: [UInt8]) -> Int {
        bytes[..<index].reduce(1) { $1 == newline ? $0 + 1 : $0 }
    }

    private static func isLayout(_ byte: UInt8) -> Bool { byte == space || byte == tab }

    private static func trimmed(_ slice: ArraySlice<UInt8>) -> ArraySlice<UInt8> {
        var trimmed = slice
        while let first = trimmed.first, isLayout(first) { trimmed = trimmed.dropFirst() }
        while let last = trimmed.last, isLayout(last) { trimmed = trimmed.dropLast() }
        return trimmed
    }
}
