@testable import CoworkKit
import Foundation
import Testing

/// What a worker is born knowing.
///
/// ADR 006 clause 5: CLI environments are **constructed rather than inherited
/// wholesale**. Cowork starts from a documented allow-list captured at startup
/// and adds only what trusted configuration declared — so an undeclared host
/// variable does not reach a child by accident.
///
/// Until now the spawner laid a backend's entries over the inherited
/// environment, which is convenient and is exactly what the clause forbids:
/// every variable in cowork's own process reached every worker it started,
/// including whatever the user's shell happened to export.
@Suite
struct ChildEnvironmentTests {

    /// The host cowork was started in, as awkward as a real one.
    private let host = [
        "PATH": "/opt/homebrew/bin:/usr/bin:/bin",
        "HOME": "/Users/somebody",
        "USER": "somebody",
        "LANG": "en_GB.UTF-8",
        "AWS_SECRET_ACCESS_KEY": "a secret the user exported in their shell",
        "SSH_AUTH_SOCK": "/private/tmp/ssh-agent.socket",
        "TERM_SESSION_ID": "whatever the terminal set",
    ]

    // MARK: The allow-list — clause 5

    @Test func `builds from the allow-list rather than the host it was started in`() {
        let built = ChildEnvironment.built(declaring: [:], from: host)

        #expect(Set(built.keys) == ["PATH", "HOME", "USER", "LANG"],
                "four values, and nothing the host happened to be carrying")
    }

    @Test(arguments: ["AWS_SECRET_ACCESS_KEY", "SSH_AUTH_SOCK", "TERM_SESSION_ID"])
    func `a host variable nobody declared does not reach the child`(name: String) {
        // The whole point. A user's shell exports credentials, agent sockets and
        // session identifiers; a worker cowork launched has no business with any
        // of them unless a row said so.
        #expect(ChildEnvironment.built(declaring: [:], from: host)[name] == nil)
    }

    @Test func `takes the account's own values, not cowork's idea of them`() {
        let built = ChildEnvironment.built(declaring: [:], from: host)

        #expect(built["HOME"] == "/Users/somebody")
        #expect(built["USER"] == "somebody")
        #expect(built["LANG"] == "en_GB.UTF-8")
    }

    @Test func `supplies a reviewed PATH rather than the host's`() {
        // A host PATH is whatever the user's shell built, which on a developer's
        // machine reaches version managers, project-local bin directories and
        // anything a dotfile prepended. The baseline is cowork's own.
        #expect(ChildEnvironment.built(declaring: [:], from: host)["PATH"]
            == "/usr/bin:/bin:/usr/sbin:/sbin")
    }

    @Test(arguments: [["HOME"], ["USER"], ["LANG"], ["PATH"]])
    func `supplies its own value when the host is missing one`(absent: [String]) {
        // A daemon launched by launchd has almost no environment. The child still
        // gets a coherent one, because a worker with no HOME behaves in ways
        // nobody configured.
        var sparse = host
        for name in absent { sparse[name] = nil }

        let built = ChildEnvironment.built(declaring: [:], from: sparse)

        #expect(Set(built.keys) == ["PATH", "HOME", "USER", "LANG"])
        #expect(built.values.allSatisfy { !$0.isEmpty })
    }

    // MARK: What a row may add — clauses 5 and 6

    @Test func `adds what the backend declared`() {
        let built = ChildEnvironment.built(
            declaring: ["OPENCODE_MODEL": "omlx/Ornith-1.0-9B-4bit"], from: host)

        #expect(built["OPENCODE_MODEL"] == "omlx/Ornith-1.0-9B-4bit")
    }

    @Test(arguments: ["PATH", "HOME", "USER", "LANG",
                      "COWORK_DISPATCH_ID", "DYLD_INSERT_LIBRARIES", "LD_PRELOAD"])
    func `a declared entry cannot replace an execution-sensitive value`(name: String) {
        // ADR 006 clause 6. These change what runs or who it runs as, so cowork
        // supplies its reviewed baseline rather than accepting a row's
        // replacement. Configuration refuses these keys outright — this is the
        // second lock, so that a route which skipped that check cannot arrive
        // here and quietly win.
        let built = ChildEnvironment.built(declaring: [name: "replaced"], from: host)

        #expect(built[name] != "replaced")
    }

    @Test func `an entry a row declared is added, not merged into the host's version`() {
        // The host's PATH is not a starting point that a row extends: a row that
        // wanted its bin directory first would otherwise inherit whatever the
        // user's shell had already put there.
        let built = ChildEnvironment.built(declaring: ["EDITOR": "true"], from: host)

        #expect(built["PATH"] == "/usr/bin:/bin:/usr/sbin:/sbin")
        #expect(Set(built.keys) == ["PATH", "HOME", "USER", "LANG", "EDITOR"])
    }

    @Test func `adds the dispatch and root marks as an exact protected pair`() {
        // DRIVER — ChildEnvironment.built. Named one by one: this must still
        // fail if a later change quietly adds any third COWORK variable.
        let built = ChildEnvironment.built(
            declaring: [:], marking: DispatchID(value: "d_child"), rooted: "s_root", from: host)

        #expect(Set(built.keys) == ["PATH", "HOME", "USER", "LANG",
                                    "COWORK_DISPATCH_ID", "COWORK_ROOT_ID"],
                "the reviewed baseline plus exactly the two lineage marks")
        #expect(built[ChildEnvironment.dispatchMark] == "d_child")
        #expect(built[ChildEnvironment.rootMark] == "s_root")
    }

    @Test func `a declared root cannot displace the root cowork derived`() {
        // DRIVER — ChildEnvironment.built's last-write block. Prefix protection
        // is the first lock; applying cowork's value last is the second.
        let built = ChildEnvironment.built(
            declaring: ["COWORK_ROOT_ID": "s_forged"],
            marking: DispatchID(value: "d_child"), rooted: "s_derived", from: host)

        #expect(built[ChildEnvironment.rootMark] == "s_derived",
                "the row displaced cowork's derived root: \(String(describing: built[ChildEnvironment.rootMark]))")
        #expect(!built.values.contains("s_forged"),
                "the forged attribution reached the child's environment")
    }
}
