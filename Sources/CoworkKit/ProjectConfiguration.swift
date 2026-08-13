import Darwin
import Foundation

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
///
/// ```
///   <projectRoot>/cowork.toml     READ. the one place.
///   <projectRoot>/../cowork.toml  NOT read. no parent search, ever.
///   nothing at <projectRoot>      nil — everything the user authorised
///   anything else                 REFUSED, and the refusal quotes no content
/// ```
///
/// **The root is a PARAMETER and never the working directory.** Nothing else
/// under `Sources/` asks the process where it is, and keeping it that way is
/// what lets a caller pass a named canonical root instead of a cwd. The
/// composition root supplies it.
///
/// **Fail closed, always** (ADR 004 clause 6): "An invalid project file may
/// cause cowork to refuse service for that project. Cowork never responds by
/// ignoring the file and exposing a broader set." The asymmetry is the whole
/// point — silence in a project file means `.absent`, and `.absent` means every
/// backend the user has, so a project's typo would not narrow it to nothing but
/// WIDEN it to everything. No file at all is the only case that answers `nil`.
public enum ProjectConfiguration {
    /// The one name a project file may have. `<projectRoot>/cowork.toml`, and
    /// no parent directory is searched: `docs/adrs/IMPLEMENTATION-GAPS.md:22`.
    public static let filename = "cowork.toml"

    /// Why a project is refused service. Every one of these leaves the project
    /// with NOTHING rather than with everything: an invalid project file may
    /// cost a project its backends, and may never win it broader ones.
    ///
    /// **Nothing here carries a byte of the file.** A project directory is
    /// untrusted and a half-saved `cowork.toml` can hold anything, including a
    /// secret on the line that would not parse — which is exactly the case
    /// redaction cannot cover, because bytes on a malformed line have not been
    /// established to be a credential yet. So a refusal names the PATH, the KEY
    /// or the PROFILE, all of which cowork either chose or validated, and never
    /// the line, the value, or the parser's own account of them.
    public enum Refused: Error, Equatable, Sendable, CustomStringConvertible {
        case unreachable(path: String, because: String)
        case notARegularFile(path: String)
        case symlinkedProjectFile(path: String)
        case notText(path: String)
        case malformed(path: String)
        case unknownKey(path: String, key: String)
        case wrongType(path: String, key: String, wanted: String)

        public var description: String {
            switch self {
            case let .unreachable(path, because):
                """
                \(path) could not be read: \(because). "I could not read it" and "there is \
                nothing here" are different facts, and only one of them may widen a project
                """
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
            case let .notText(path):
                "\(path) is not UTF-8 text"
            case let .malformed(path):
                """
                \(path) is not readable TOML. A project file cowork cannot parse refuses service \
                for this project rather than reading as no file at all, which would expose every \
                backend the user has. Where the fault is goes unsaid on purpose: the parser's \
                account of it quotes the line it choked on, and a line cowork could not parse is \
                a run of untrusted bytes that may be a secret nobody has established is one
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

    /// Why what a project selected cannot be served, once the global file it
    /// selects against is known.
    ///
    /// Separate from `Refused` because these are faults of the PAIR: the file
    /// parsed, and what it names does not exist or cannot reach anything. Both
    /// are refused at LOAD rather than on the first dispatch — a selection that
    /// cannot resolve is a static mistake in a file (ADR 005 clause 4), and
    /// discovering it later means a server that started cleanly and then refuses
    /// everything, which reads as a broken product rather than as a typo.
    public enum UnusableSelection: Error, Equatable, Sendable, CustomStringConvertible {
        /// The selection does not resolve against the profiles the global file
        /// declares.
        case cannotResolve(ProfileResolution.Invalid)
        /// A selected profile's member can only ever expand to nothing in this
        /// build, so serving it would hand the project a grant that reaches no
        /// backend at all with nothing anywhere saying why.
        case grantReachesNothing(profile: String, provider: String)

        public var description: String {
            switch self {
            case let .cannotResolve(why):
                "this project's profile selection cannot be resolved: \(Self.naming(why))"
            case let .grantReachesNothing(profile, provider):
                """
                `profile.\(profile)` grants the whole provider `\(provider)`, and a whole-provider \
                grant expands to the models discovered from that provider — of which this build \
                discovers none. The only thing that member can expand to is nothing, so it is \
                refused where it was written rather than served as a project that can reach no \
                backend at all. Name the models instead: `models = ["\(provider)/<model>"]`
                """
            }
        }

        /// What went wrong, in words that name the profile — a caller reading
        /// "your selection is invalid" has to go looking, and one reading
        /// "`saef` is not a profile the global configuration declares" is done.
        private static func naming(_ why: ProfileResolution.Invalid) -> String {
            switch why {
            case let .duplicateProfileDeclared(name):
                """
                `profile.\(name)` is declared twice in the global configuration, so which one a \
                project gets would be decided by where it happens to sit in the file
                """
            case let .duplicateProfileSelected(name):
                """
                `\(name)` is selected twice. A profile is an allow-list and never a ranking, so \
                naming one twice is a mistake rather than weight
                """
            case let .unknownProfileSelected(name):
                "`\(name)` is not a profile the global configuration declares"
            case let .unknownCLIBackend(profile, named):
                "`profile.\(profile)` names the CLI backend `\(named)`, which is not configured"
            case let .undeclaredProvider(profile, named):
                "`profile.\(profile)` names the provider `\(named)`, which is not declared"
            }
        }
    }

    /// Exactly `<projectRoot>/cowork.toml`, or `nil` when there is no such
    /// entry. No parent-directory search.
    ///
    /// Opened with `O_NOFOLLOW`, which is the enforcement rather than the
    /// diagnostic: `lstat` below says a link is what is there so the refusal can
    /// say so, and the flag is what guarantees that a link swapped in after that
    /// look is still not followed.
    public static func read(projectRoot: String) throws(Refused) -> ProjectFile? {
        // ONE path, built from the root the caller named. No walk upwards: a
        // repository checked out inside another one would otherwise inherit a
        // narrowing nobody wrote for it, and widen again the day the outer file
        // is deleted.
        let path = (projectRoot as NSString).appendingPathComponent(filename)

        var link = stat()
        if lstat(path, &link) == 0, (link.st_mode & S_IFMT) == S_IFLNK {
            throw .symlinkedProjectFile(path: path)
        }

        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            let failure = errno
            switch failure {
            case ENOENT:
                // THE ONE CASE THAT IS NOT A REFUSAL. There is no file, so this
                // project asked for nothing and keeps everything its user
                // authorised. Every other errno is a file cowork could not read,
                // which is a different fact and may not widen anything.
                return nil
            case ELOOP, EMLINK:
                throw .symlinkedProjectFile(path: path)
            default:
                throw .unreachable(path: path, because: String(cString: strerror(failure)))
            }
        }
        defer { close(descriptor) }

        // Asked on the DESCRIPTOR the bytes come from rather than on the
        // pathname a second time, so what is established is a fact about the
        // object cowork is about to read.
        var facts = stat()
        guard fstat(descriptor, &facts) == 0 else {
            throw .unreachable(path: path, because: String(cString: strerror(errno)))
        }
        guard (facts.st_mode & S_IFMT) == S_IFREG else {
            throw .notARegularFile(path: path)
        }
        guard let bytes = ConfigurationSource.wholeFile(descriptor) else {
            throw .unreachable(path: path, because: String(cString: strerror(errno)))
        }
        guard let text = String(bytes: bytes, encoding: .utf8) else {
            throw .notText(path: path)
        }

        let document: [String: CoworkTOML.Value]
        do {
            document = try CoworkTOML.read(text)
        } catch {
            throw .malformed(path: path)
        }

        // The SAME closed schema the global reader applies to a project
        // document, so `profiels = []` is refused by one rule in one place
        // rather than by two that can drift apart.
        do {
            return ProjectFile(selection: try Configuration.selection(in: document))
        } catch {
            switch error {
            case let .unknownKey(_, key):
                throw .unknownKey(path: path, key: key)
            case let .wrongType(_, key, wanted):
                throw .wrongType(path: path, key: key, wanted: wanted)
            default:
                // `selection(in:)` raises no other case today. Refusing rather
                // than passing it over anyway: a case added there later must
                // cost this project its backends, never widen it.
                throw .malformed(path: path)
            }
        }
    }
}

extension Configuration {

    /// The global file joined to what the project asked for.
    ///
    /// **`project` takes no default value, deliberately.** The defect this
    /// closes existed precisely because `selection:` had one: the composition
    /// root could omit it, every shipped process therefore ran with
    /// `ProfileSelection.absent`, and every profile-masking filter in the build
    /// was a no-op that nobody noticed for the life of the product. Omission
    /// must not compile.
    ///
    /// Untyped `throws` because two different faults arrive here: the global
    /// file being invalid, and what the project selected being unusable against
    /// it.
    public static func read(source text: String, project: ProjectFile?) throws -> Configuration {
        let global = try read(source: text)
        // No file at all. `.absent` is left exactly where it was, which is what
        // keeps a project without a `cowork.toml` able to reach everything its
        // user authorised.
        guard let project else { return global }
        let joined = global.selecting(project.selection)
        try joined.establishSelection()
        return joined
    }

    /// The same snapshot, carrying what a project asked for.
    ///
    /// Field by field rather than through a mutation, so a field added to
    /// `Configuration` and forgotten here is a compile error rather than a value
    /// silently reset to its default on the one path the product uses.
    func selecting(_ selection: ProfileSelection) -> Configuration {
        Configuration(backends: backends,
                      unrunnableBackends: unrunnableBackends,
                      configuredExecutables: configuredExecutables,
                      providers: providers,
                      declaredProviderPaths: declaredProviderPaths,
                      profiles: profiles,
                      selection: selection,
                      unimplemented: unimplemented,
                      retention: retention,
                      // Carried from the GLOBAL file, never joined from the
                      // project's: a project that could add itself to this list
                      // would be a project granting itself authority.
                      trustedRoleProjects: trustedRoleProjects)
    }

    /// What this project selected, established against what the global file
    /// declares — at LOAD, before a single tool is served.
    func establishSelection() throws(ProjectConfiguration.UnusableSelection) {
        guard case let .selecting(names) = selection else { return }

        let visible: Set<VisibleBackend>
        do {
            visible = try resolvedVisibility() ?? []
        } catch {
            throw .cannotResolve(error)
        }

        // THE FENCE. `ProfileResolution.expand(.provider(name))` reads
        // `catalogue.discovered`, and the catalogue built for a snapshot has
        // nothing discovered in it, so a whole-provider grant expands to
        // nothing. That gap is recorded as its own planned row and closing it is
        // not this slice's job — but wiring a project's selection into the
        // product makes it REACHABLE for the first time, and the first user to
        // write the one line the ADR documents would get a project that can name
        // nothing, with every tool agreeing and nothing anywhere saying why.
        //
        // Asked as a QUESTION — did this member reach any model at all — rather
        // than asserted against the spelling, so the day discovery is populated
        // this fence dissolves on its own instead of refusing a grant that works.
        for name in names {
            guard let profile = profiles.first(where: { $0.name == name }) else { continue }
            for case let .provider(provider) in profile.members {
                let reaches = visible.contains {
                    if case let .model(from, _) = $0.identity { from == provider } else { false }
                }
                guard reaches else {
                    throw .grantReachesNothing(profile: name, provider: provider)
                }
            }
        }
    }
}
