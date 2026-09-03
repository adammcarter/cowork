import Foundation

/// A pointer to a secret, never the secret.
///
/// ADR 006 clause 1: configuration stores references and only reviewed
/// reference forms are accepted. A literal secret in a config file is refused
/// rather than used — because a config file is copied, diffed, pasted into
/// issues and committed, and a secret that has been in one is already spent.
public struct CredentialReference: Equatable, Sendable {
    /// The only form there is today. Written out rather than assumed, so
    /// adding another is a decision somebody makes on purpose.
    public enum Form: String, Equatable, Sendable {
        case environment = "env"
    }

    /// The most ASCII characters a credential name may carry, INCLUSIVE.
    ///
    /// ADR 032 clause 16. The bound belongs here rather than to the credential
    /// file's parser, and the reason is not tidiness: a parser-only limit lets
    /// configuration accept an `env:NAME` the file could never legally define —
    /// an unreachable reference by construction, and one nobody would find
    /// until a dispatch failed with a credential reported as "absent" from a
    /// file it could not have been written into.
    public static let nameCeiling = 256

    public let form: Form
    /// What to look under. For `env`, the variable's name.
    public let name: String

    /// Read a reference as configuration writes it: `env:ANTHROPIC_API_KEY`.
    /// Anything that is not a recognised form is refused, which is what stops
    /// a bare value being mistaken for a pointer to one.
    public init?(configValue: String) {
        let parts = configValue.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2,
              let form = Form(rawValue: String(parts[0])),
              Self.isAName(String(parts[1]))
        else { return nil }
        self.form = form
        name = String(parts[1])
    }

    public init(form: Form, name: String) {
        self.form = form
        self.name = name
    }

    /// The reference as configuration writes it, `env:NAME` — the one spelling
    /// that can be written down and read back by `init(configValue:)`. It is
    /// what a detached record carries, so a later cowork can resolve the same
    /// credential it never saw and redact it. A name, never a value.
    public var configValue: String { "\(form.rawValue):\(name)" }

    /// The ONE validator, asked by the configuration reader and by the
    /// credential file's parser (ADR 032 clause 16).
    ///
    /// ```
    ///   THE SHAPE   [A-Za-z_][A-Za-z0-9_]*
    ///   THE BOUND   256 ASCII characters INCLUSIVE
    /// ```
    ///
    /// ASCII deliberately. The bound is stated in characters, and a name whose
    /// bytes and characters disagree is a bound two readers would measure
    /// differently — which is the exact failure one shared validator exists to
    /// prevent.
    public static func isAName(_ candidate: String) -> Bool {
        let bytes = Array(candidate.utf8)
        guard let first = bytes.first, bytes.count <= nameCeiling else { return false }
        guard isALetterOrUnderscore(first) else { return false }
        return bytes.dropFirst().allSatisfy { isALetterOrUnderscore($0) || ($0 >= 0x30 && $0 <= 0x39) }
    }

    private static func isALetterOrUnderscore(_ byte: UInt8) -> Bool {
        (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A) || byte == 0x5F
    }
}

/// The five answers a credential lookup can give, as one vocabulary throughout
/// (ADR 032 clause 14).
///
/// A word each, because a refusal a caller cannot branch on without parsing
/// English is the thing ADR 016 clause 4 refuses. `absent` is one of them even
/// though it is carried by a `nil` rather than by a throw: the claim the whole
/// ADR exists to make is that a source fault is never reported as an absent
/// credential, and that claim is only checkable when absence has a word of its
/// own to be distinguished FROM.
public enum CredentialOutcome: String, Equatable, Sendable {
    /// The reference names nothing: the environment does not hold it and the
    /// file either does not exist or does not define it.
    case absent = "credential.absent"
    /// Cowork could not establish anything. An observation about the resolver,
    /// never an assertion about the file.
    case unavailable = "credential.unavailable"
    /// A positive violation of the trust predicate.
    case untrusted = "credential.untrusted"
    /// Past the ceiling, established by the reader.
    case oversized = "credential.oversized"
    /// The whole-file parse refused it.
    case malformed = "credential.malformed"
}

/// Why a lookup could not answer with a value or with absence.
///
/// Round one of the design's sharpest finding, and the spike's own error: a
/// `String?` has one word for "not set" and none for "unreadable", and with
/// `credentialMissing` already thrown on nil an unreadable file would have made
/// cowork STATE that the credential was missing. Four of the five outcomes are
/// carried here; the fifth, `absent`, is the `nil`.
///
/// **Nothing in here ever quotes the file** (ADR 032 clause 19). A parse failure
/// carries the path, the line NUMBER and the structural fault — never the line,
/// never a candidate value, and a name only once it has validated, because bytes
/// on a malformed line are not yet known to be a credential and the redaction
/// that protects a resolved secret cannot protect this one.
public enum CredentialFault: Error, Equatable, Sendable {
    /// Cowork could not look. Never an assertion about the file.
    case unavailable(String)
    /// The trust predicate was positively violated.
    case untrusted(String)
    /// Past the byte ceiling.
    case oversized(String)
    /// The whole-file parse refused it.
    case malformed(String)

    public var outcome: CredentialOutcome {
        switch self {
        case .unavailable: .unavailable
        case .untrusted: .untrusted
        case .oversized: .oversized
        case .malformed: .malformed
        }
    }

    /// The word a caller branches on.
    public var name: String { outcome.rawValue }

    /// What happened, in cowork's own words. Structural throughout: it names
    /// the object and the fault and never repeats a byte of the file.
    public var detail: String {
        switch self {
        case let .unavailable(why), let .untrusted(why),
             let .oversized(why), let .malformed(why):
            why
        }
    }

    public var message: String { "\(name): \(detail)" }
}

/// Where a credential's value is looked up when the moment comes.
///
/// A seam, because resolution is I/O — and because the test for "a missing
/// credential stops the dispatch" must not depend on the machine it runs on.
///
/// The signature carries TYPED FAILURE (ADR 032 clause 14). `nil` is absence
/// and nothing else; a source cowork could not read, could not trust, or could
/// not parse throws and says which. An optional that collapsed five answers
/// into one would be exactly the false statement this ADR was written to stop.
public protocol Credentials: Sendable {
    func value(of reference: CredentialReference) throws(CredentialFault) -> String?
}

/// The process environment cowork started with.
///
/// It has no source faults to report: a variable is set to something usable or
/// it is not, and there is no third answer a reader of an environment can give.
public struct EnvironmentCredentials: Credentials {
    private let environment: [String: String]

    public init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.environment = environment
    }

    public func value(of reference: CredentialReference) throws(CredentialFault) -> String? {
        supplied(reference)
    }

    /// The same question, asked where a typed throw would only be noise —
    /// preflight's gate is "does the environment already supply this name",
    /// and it must use exactly this rule or it would skip over the very
    /// station about to fall back to the file (ADR 032 clause 13).
    public func supplied(_ reference: CredentialReference) -> String? {
        guard let value = environment[reference.name], !value.isEmpty else { return nil }
        // An empty variable is a variable somebody meant to set and did not.
        // Treating it as a credential sends an empty bearer token and blames
        // the provider for rejecting it.
        return value
    }
}

/// The file beside the configuration first, then the environment.
///
/// **THIS ORDER WAS REVERSED ON 2026-09-03, AND THE COST IT WAS ACCEPTED FOR
/// CAME DUE FIRST.** ADR 032 clause 2 gave the process environment the higher
/// precedence to keep a per-run override, and stated the exposure plainly: a
/// stale but still-valid exported credential authorises against the wrong
/// account and, being valid, produces no rejection anywhere to reveal it.
///
/// That is what happened. A key set once with `launchctl setenv` — in no shell
/// profile, so invisible to anyone reading their dotfiles — shadowed the working
/// key its owner had deliberately written into the file. Every dispatch on that
/// row failed with the harness's own "the provided API key is invalid", which
/// names the ENVIRONMENT VARIABLE as the source and so reads as the file being
/// wrong. Two sessions measured it independently before the cause was found.
///
/// So the file wins. It is the one place a person edits on purpose, and losing
/// to something a launcher exported makes writing it pointless.
///
/// The environment is KEPT as the fallback rather than removed. A name the file
/// does not carry still resolves from the launch environment, which is what a
/// machine with no credential file, a container, and a one-off run with a
/// variable in front of the command all rely on. What is gone is a silent
/// override of a value somebody wrote down.
public struct ResolvedCredentials: Credentials {
    private let launch: EnvironmentCredentials
    private let file: CredentialFile?

    public init(launch: EnvironmentCredentials, file: CredentialFile?) {
        self.launch = launch
        self.file = file
    }

    public func value(of reference: CredentialReference) throws(CredentialFault) -> String? {
        // The FILE is asked first, and a fault reading it is thrown rather than
        // swallowed: a file that exists and cannot be trusted is a different
        // answer from one carrying nothing, and falling through to the
        // environment would turn "your credential file is wrong" into a run
        // against whatever was exported — this same failure wearing a hat.
        if let file, let written = try file.value(of: reference) { return written }
        // Only where the file said nothing at all.
        return launch.supplied(reference)
    }
}
