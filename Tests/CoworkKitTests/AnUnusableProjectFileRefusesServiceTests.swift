//: @use-case:dispatch.profiles.an_unusable_project_file_costs_the_project_and_never_widens_it
import CoworkKit
import Foundation
import Testing

/// **A project file cowork cannot make sense of costs that project its
/// backends. It never wins it broader ones.**
///
/// ADR 004 clause 6, and it is the only asymmetry that matters here: "An invalid
/// project file may cause cowork to refuse service for that project. Cowork
/// never responds by ignoring the file and exposing a broader set."
///
/// ```
///   profiles = ["safe"]     a selection
///   profiels = ["safe"]     REFUSED BY NAME  — not silence, which means ALL
///   profiles = [           REFUSED           — not "no file", which means ALL
///   <a directory>          REFUSED           — not "no file", which means ALL
///   <mode 000>             REFUSED           — not "no file", which means ALL
///   profiles = ["typo"]    REFUSED BY NAME   — at LOAD, not on the first call
/// ```
///
/// Every arm below is one step of that ladder, and each is written as a state
/// that could plausibly reach a real project directory: a misspelling, a half
/// saved file, a directory an editor or a sync client made, a file whose
/// permissions somebody changed, a profile that was renamed in the global file
/// and not here.
///
/// The refusal has to NAME the offending thing. A project agent reading "your
/// project file is invalid" has to go looking; one reading "`profiels`" is
/// already done. That is why every assertion here reads what the refusal said
/// rather than only that one happened.
@Suite
struct AnUnusableProjectFileRefusesServiceTests {

    private static let global = """
    [cli.alpha]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"

    [cli.secret]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"

    [profile.safe]
    cli = ["alpha"]
    """

    // MARK: A4 — a key a project file may not carry, named back

    @Test(arguments: ["profiels", "profile", "cli", "provider", "retention", "roles"])
    func `refuses a top-level key a project file may not carry, and names it`(key: String) throws {
        // Worse in a project file than in the global one: silence here means
        // `.absent`, and `.absent` means EVERY backend the user has. So a
        // project's typo does not narrow it to nothing — it widens the project
        // to everything, which is the one direction ADR 004 clause 6 forbids.
        //
        // `provider` is on this list ON PURPOSE. Project-declared endpoint
        // providers are a later station; until then the key is refused by name
        // rather than parsed, because a project that could declare a provider
        // could reach a host its user never authorised.
        let project = try ProjectDirectory()
        try project.writingProjectFile("\(key) = []")

        do {
            let read = try ProjectConfiguration.read(projectRoot: project.path)
            Issue.record("""
                `\(key)` was passed over rather than refused, so a project file this build does \
                not understand took effect as silence — and silence is every backend the user \
                has. It came back with \(String(describing: read?.selection))
                """)
        } catch {
            #expect(said(error).contains(key), """
                refused, but without naming `\(key)`, so the author of the file is sent hunting \
                for which line was wrong: \(said(error))
                """)
        }
    }

    // MARK: A5 — a file that will not parse is not a file that is not there

    @Test(arguments: [#"profiles = ["#,
                      #"profiles = "unterminated"#,
                      #"= ["safe"]"#,
                      #"[profile"#])
    func `refuses a project file it cannot parse rather than reading it as no file`(
        text: String
    ) throws {
        // Four shapes an interrupted save actually leaves behind. Degrading any
        // of them to `.absent` is the failure with the widest blast radius in
        // this whole slice: the project ends up with more than it asked for, and
        // nothing anywhere says so.
        let project = try ProjectDirectory()
        try project.writingProjectFile(text)

        do {
            let read = try ProjectConfiguration.read(projectRoot: project.path)
            Issue.record("""
                a project file that is not TOML at all was read as \
                \(String(describing: read?.selection)). A half-written file must cost this \
                project its backends, never widen it to every backend the user has
                """)
        } catch {
            // Only that it refused. WHICH parse error it was is the decoder's
            // business, and a test that pinned the wording would break on a
            // toolchain bump while proving nothing about cowork.
        }
    }

    @Test func `refuses a directory standing where the project file should be`() throws {
        let project = try ProjectDirectory()
        try project.makingProjectFileADirectory()

        do {
            let read = try ProjectConfiguration.read(projectRoot: project.path)
            Issue.record("""
                a DIRECTORY at \(project.projectFilePath) was answered as \
                \(String(describing: read?.selection)). "I could not read it" and "there is \
                nothing here" are different facts, and only one of them may widen a project
                """)
        } catch {}
    }

    @Test func `refuses a project file it is not allowed to read`() throws {
        // The other half of "unreadable". A file whose permissions were changed
        // is present and says something; cowork simply cannot see what. Reading
        // that as an absent file hands the project everything, on the strength
        // of a file whose contents nobody looked at.
        let project = try ProjectDirectory()
        try project.writingProjectFile(#"profiles = ["safe"]"#)
        try FileManager.default.setAttributes([.posixPermissions: 0],
                                              ofItemAtPath: project.projectFilePath)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600],
                                                   ofItemAtPath: project.projectFilePath)
        }

        do {
            let read = try ProjectConfiguration.read(projectRoot: project.path)
            Issue.record("""
                an unreadable project file was answered as \(String(describing: read?.selection)). \
                A project narrowed by a file cowork cannot open must lose its backends, not gain \
                the ones the file was there to keep away
                """)
        } catch {}
    }

    // MARK: A6 — a profile nobody declared, refused where it was written

    @Test func `refuses a selection naming a profile nobody declared, and names it`() throws {
        // At LOAD. A selection that cannot resolve is a static mistake in a file
        // (ADR 005 clause 4) and it stays wrong; discovering it on the first
        // dispatch means a server that started cleanly and then refuses
        // everything, which reads as a broken product rather than as a typo.
        let project = try ProjectDirectory()
        try project.writingProjectFile(#"profiles = ["saef"]"#)

        do {
            let file = try Configuration.read(
                source: Self.global,
                project: try ProjectConfiguration.read(projectRoot: project.path))
            Issue.record("""
                a project selecting the undeclared profile `saef` loaded without complaint, and \
                what it may name is \(String(describing: try? file.visibleCLIBackends())). A \
                misspelled profile must be refused where it was written, rather than resolving \
                to an empty world or a full one
                """)
        } catch {
            #expect(said(error).contains("saef"), """
                refused, but without naming the profile that could not be found, so the reader \
                of this message cannot tell a misspelling from a global file that changed under \
                them: \(said(error))
                """)
        }
    }
}
//: @use-case:end dispatch.profiles.an_unusable_project_file_costs_the_project_and_never_widens_it
