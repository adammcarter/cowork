import Foundation

// ===========================================================================
//  MINIMUM INTERFACE FOR THE RED SET — NOT IMPLEMENTED. FOR THE BUILDER.
//
//  Nothing in this file reads a project file. It exists only so the failing
//  tests in
//
//      Tests/CoworkKitTests/AProjectFileIsReadFromExactlyOnePlaceTests.swift
//      Tests/CoworkKitTests/AnUnusableProjectFileRefusesServiceTests.swift
//      Tests/CoworkKitTests/TheSelectionTheReaderProducedIsWhatMasksTests.swift
//
//  can be COMPILED and observed to fail against the behaviour they demand,
//  rather than failing to build. Every body below is the product's behaviour
//  TODAY — a project's `cowork.toml` is never read, and every shipped process
//  therefore runs with `ProfileSelection.absent`, which is the measured defect
//  these tests exist to close.
//
//  WHAT THE BUILDER OWES, and the tests that grade each of them:
//
//    1. `ProjectConfiguration.read(projectRoot:)` opens exactly
//       `<projectRoot>/cowork.toml`, with NO parent-directory search, through
//       `O_NOFOLLOW`, and answers `nil` only when no such entry exists.
//       Everything else — unreadable, a directory, a symlink, malformed TOML,
//       an unknown top-level key — REFUSES BY NAME. ADR 004 clause 6: cowork
//       may refuse service for a project, and never responds by ignoring the
//       file and exposing a broader set.
//
//    2. `Configuration.read(source:project:)` CARRIES that selection into the
//       snapshot, and validates it against the declared profiles at LOAD.
//       The parameter is deliberately spelled without a default: the defect
//       being closed here exists precisely because `selection:` had one
//       (Configuration.swift:198), so the composition root could omit it and
//       nobody noticed for the life of the product. Whatever the final
//       signature is, OMISSION MUST NOT COMPILE.
//
//    3. `main.swift` supplies the root as a PARAMETER —
//       `FileManager.default.currentDirectoryPath` — rather than any module
//       under `Sources/` reading the working directory for itself. A refusal
//       there exits 78 (EX_CONFIG) before `server.start` is reached, beside
//       every other configuration refusal.
//
//  The error surface below is a SUGGESTION, not a decision. The tests assert
//  on what a refusal SAYS (the offending key, profile or provider is named,
//  and no byte of the file's contents appears), never on which case it is, so
//  the builder is free to reshape or retype these.
// ===========================================================================

/// What a project's own `cowork.toml` asked for — untrusted, and carrying
/// exactly one thing this build reads (ADR 004 clause 2).
///
/// A struct rather than a bare `ProfileSelection` because the project file is a
/// place, not a value: `nil` means "no file at all", which is a different
/// statement from a file that named no profiles.
public struct ProjectFile: Equatable, Sendable {
    public let selection: ProfileSelection

    public init(selection: ProfileSelection) {
        self.selection = selection
    }
}

/// The project's own file, read from exactly one place.
public enum ProjectConfiguration {
    /// The one name a project file may have. `<projectRoot>/cowork.toml`, and
    /// no parent directory is searched: `docs/adrs/IMPLEMENTATION-GAPS.md:22`.
    public static let filename = "cowork.toml"

    /// Why a project is refused service. Every one of these leaves the project
    /// with NOTHING rather than with everything: an invalid project file may
    /// cost a project its backends, and may never win it broader ones.
    public enum Refused: Error, Equatable, Sendable, CustomStringConvertible {
        case unreachable(path: String, because: String)
        case notARegularFile(path: String)
        case symlinkedProjectFile(path: String)
        case malformed(path: String, because: String)
        case unknownKey(path: String, key: String)
        case wrongType(path: String, key: String, wanted: String)

        public var description: String {
            switch self {
            case let .unreachable(path, because):
                "\(path) could not be read: \(because)"
            case let .notARegularFile(path):
                """
                \(path) is not a regular file. A project's profile selection is a file cowork \
                reads, and it will not invent a selection for anything else
                """
            case let .symlinkedProjectFile(path):
                """
                \(path) is a symlink. A project directory is not trusted, so a link there would \
                let something outside the project decide which bytes cowork parses — and cowork \
                would then be reading a file it was never pointed at
                """
            case let .malformed(path, because):
                """
                \(path) is not readable TOML: \(because). A project file cowork cannot parse \
                refuses service for this project rather than reading as no file at all, which \
                would expose every backend the user has
                """
            case let .unknownKey(path, key):
                """
                \(path) carries `\(key)`, which a project file may not. A project selects global \
                profiles and declares nothing, so an unrecognised key is a mistake this build \
                names rather than passes over — passing it over is how `profiels = []` reads as \
                silence and widens what a repository reaches
                """
            case let .wrongType(path, key, wanted):
                "\(path): `\(key)` must be \(wanted)"
            }
        }
    }

    /// Exactly `<projectRoot>/cowork.toml`, or `nil` when there is no such
    /// entry. No parent-directory search.
    ///
    /// **NOT BUILT — see the banner at the top of this file.** Answering `nil`
    /// unconditionally is exactly what the shipped product does today, so every
    /// test that grades this reads as red for the reason it was written.
    public static func read(projectRoot: String) throws(Refused) -> ProjectFile? {
        nil
    }
}

extension Configuration {
    /// The global file joined to what the project asked for — the join the
    /// product has never had.
    ///
    /// **NOT BUILT — see the banner at the top of this file.** It reads the
    /// global file and DISCARDS `project`, which is the measured defect: the
    /// masking guards `Dispatcher`, `Capabilities`, `Catalogue` and `Hands`
    /// already implement are correct and are simply never given a selection.
    ///
    /// Untyped `throws` only because the builder owns which error a project's
    /// unusable selection is refused as; the tests catch anything and assert on
    /// what it says.
    public static func read(source text: String, project: ProjectFile?) throws -> Configuration {
        try read(source: text)
    }
}
