import Foundation

/// The environment a worker is born with.
///
/// ADR 006 clause 5: constructed, never inherited wholesale. Cowork starts from
/// a documented allow-list of account and operating-system values and adds only
/// what trusted configuration declared, so an undeclared host variable does not
/// reach a child by accident.
///
/// That accident is the ordinary case, not an exotic one. A developer's shell
/// exports credentials, agent sockets and session identifiers as a matter of
/// course; a worker cowork launched has no business with any of them, and
/// inheriting them is how a task that was never given a secret ends up able to
/// use one.
public enum ChildEnvironment {

    /// The allow-list, written out rather than derived.
    ///
    /// Four values, which is what four real agent CLIs needed in the legacy
    /// implementation — the list is short because every addition is a decision
    /// somebody has to make on purpose, not a default that grows.
    static let inherited = ["HOME", "USER", "LANG"]

    /// Cowork's own, rather than the host's. A host `PATH` is whatever a shell
    /// built: version managers, project-local bin directories, anything a
    /// dotfile prepended. None of that is reviewed, and all of it changes which
    /// program a worker's command name resolves to.
    static let reviewedPath = "/usr/bin:/bin:/usr/sbin:/sbin"

    /// What a row may never set, because these decide what runs, who it runs
    /// as, and what is loaded into the process before its own code (ADR 006
    /// clause 6). `Configuration` refuses them at load; this is the second lock,
    /// so a route that skipped that check cannot arrive here and quietly win.
    static let protectedExactly: Set<String> =
        Set(["PATH", "HOME", "USER", "LANG"]).union(shellStartup)

    /// The shell-startup variables clause 6 names alongside the loader ones, in
    /// its own words: *"or shell-startup variables"*.
    ///
    /// They belong here for exactly the reason `DYLD_INSERT_LIBRARIES` does. A
    /// worker is not one process; it is a process that runs shells — cowork
    /// launches CLI rows through `/bin/sh` itself, and an agent CLI shells out
    /// for every command it is asked to run. Each name below is read by one of
    /// those shells BEFORE it reaches the command it was given, so a row setting
    /// one is not configuring a worker, it is choosing what the worker executes.
    ///
    /// Written out rather than pattern-matched, because the cost of guessing is
    /// asymmetric: a name missing from this list is a hole, and a name wrongly
    /// in it merely takes a setting away from somebody. Exact matches only, so
    /// `ENVIRONMENT`, `SHELLCHECK_OPTS` and `BASH_ENV_FILE` are still ordinary
    /// keys — `ENV` is three letters, and a prefix rule here would be a bug.
    static let shellStartup: Set<String> = [
        "BASH_ENV",       // bash sources this file for every NON-interactive shell
        "ENV",            // sh, ksh and zsh-as-sh source theirs the same way
        "ZDOTDIR",        // zsh reads .zshenv from here, scripts included
        "SHELL",          // which shell anything that shells out will run
        "IFS",            // what an unquoted expansion splits into
        "CDPATH",         // where a relative `cd` actually lands
        "SHELLOPTS",      // bash turns these options on at startup...
        "BASHOPTS",
        "PS4",            // ...and under xtrace this is expanded, substitutions and all
        "PROMPT_COMMAND", // bash runs it as a command
    ]

    /// The exec-time mark of ADR 022 clause 7. Named here rather than spelled
    /// out at each use, because a search for cowork's descendants and the spawn
    /// that marks them have to agree exactly or the search finds nothing.
    public static let dispatchMark = "COWORK_DISPATCH_ID"
    /// The server root follows a worker into a nested accepting server, beside
    /// the dispatch mark in the final, non-displaceable block below.
    public static let rootMark = "COWORK_ROOT_ID"
    /// `BASH_FUNC_` is the shell-startup rule's prefix half. Bash imports an
    /// exported function from `BASH_FUNC_ls%%`, and a child bash then runs that
    /// definition wherever the script says `ls`. The `%%` cannot appear in a
    /// bare TOML key, but it can in a quoted one, so the prefix is what closes
    /// it rather than any single name.
    static let protectedPrefixes = ["COWORK_", "DYLD_", "LD_", "BASH_FUNC_"]

    public static func isProtected(_ key: String) -> Bool {
        protectedExactly.contains(key) || protectedPrefixes.contains { key.hasPrefix($0) }
    }

    /// Why an environment key SOMEBODY SUPPLIED may not be admitted, or `nil`
    /// when it may.
    ///
    /// The two locks in one place, because there are now two roads to them. A
    /// `[cli.*.env]` or `[mcp.*.env]` entry meets them at LOAD, where the person
    /// who wrote the line is the one who sees the refusal; an entry a DISPATCH
    /// supplies inline meets them at resolve, before anything is spawned. One
    /// function rather than a copy per road, on this codebase's own rule: two
    /// spellings of a security check are two things that can come to differ, and
    /// the one that drifts is the one nobody is reading.
    public enum NotAdmitted: Equatable, Sendable {
        /// ADR 006 clause 6: this key decides what runs, who it runs as, or what
        /// is loaded into the process before its own code.
        case protectedKey
        /// ADR 006 clause 1: a literal secret, refused by the name it was
        /// written under, with the credential pair that should carry it instead.
        case credentialShaped(instead: String)
    }

    public static func notAdmitting(_ key: String) -> NotAdmitted? {
        if isProtected(key) { return .protectedKey }
        if CredentialShapedName.isACredentialEnvironmentName(key) {
            return .credentialShaped(instead: CredentialShapedName.theCredentialPair(naming: key))
        }
        return nil
    }

    /// The child's environment: the allow-list, then what the backend declared.
    ///
    /// `host` is cowork's own environment, passed in rather than read here so
    /// the rule can be tested without depending on the machine the test runs on.
    /// `marking` is cowork's own exec-time mark (ADR 022 clause 7), applied
    /// after everything else and unable to be displaced. It is what still
    /// identifies a process as this dispatch's when the process group no longer
    /// does — a vendor CLI may put a helper in another group, or let launchd
    /// adopt it, and group membership then says nothing.
    /// `rooted` is the original server root that follows a nested worker. Like
    /// the dispatch mark, it is cowork's value and no row may displace it.
    ///
    /// `holdingAConversation` adds the turn channel and NOTHING else, and only
    /// when it is true. The shipped exact set stays exactly true for a one-shot
    /// worker, which is what pins it — see `DeclarationChannel.sessionEnvironment`.
    public static func built(
        declaring declared: [String: String],
        marking dispatch: DispatchID? = nil,
        rooted root: String? = nil,
        offering channel: DeclarationChannel? = nil,
        holdingAConversation interactive: Bool = false,
        from host: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        var environment = [String: String]()
        environment["PATH"] = reviewedPath
        for name in inherited {
            // Cowork's own value when the host has none: a daemon launched by
            // launchd has almost no environment, and a worker with no HOME
            // behaves in ways nobody configured.
            environment[name] = host[name] ?? fallback(for: name)
        }
        // Added last and unable to displace anything above it. A row that could
        // replace PATH could choose which program runs; one that could set
        // DYLD_INSERT_LIBRARIES could run its own code inside somebody else's.
        for (key, value) in declared where !isProtected(key) {
            environment[key] = value
        }
        // Last, so nothing can forge or overwrite it. The key is already
        // protected against configuration, but protection alone left the mark
        // reserved and never set — half a mechanism.
        if let dispatch {
            environment[dispatchMark] = dispatch.value
        }
        if let root {
            environment[rootMark] = root
        }
        // The one door in, and only for the dispatch it was made for. Also
        // last: a row that could set these could point a worker at another
        // dispatch's channel, or at a path of its choosing.
        if let channel {
            environment.merge(interactive ? channel.sessionEnvironment : channel.environment) {
                _, mine in mine
            }
        }
        return environment
    }

    private static func fallback(for name: String) -> String {
        switch name {
        case "HOME": NSHomeDirectory()
        case "USER": NSUserName()
        case "LANG": "en_US.UTF-8"
        default: ""
        }
    }
}
