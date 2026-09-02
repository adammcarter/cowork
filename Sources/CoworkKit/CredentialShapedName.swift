import Foundation

/// What a credential is CALLED — one vocabulary, asked by two readers.
///
/// A provider's URL query parameter and a CLI row's environment variable are
/// two places a user writes a secret, and cowork refuses both on the NAME
/// rather than on the value (ADR 006 clause 1, ADR 008 clause 6). The names
/// themselves are the same names in both places, so they are defined ONCE:
/// a vocabulary kept in two lists is a vocabulary that disagrees with itself
/// the first time somebody extends one of them, and the half nobody updated is
/// then a door left open in exactly the shape of the door that was closed.
///
/// ```
///   THE VOCABULARY   one set, below, in normalised form
///   A QUERY NAME     the WHOLE name, normalised, must be in it
///   AN ENVIRONMENT   any TRAILING part of the name, normalised, must be in it
///     VARIABLE NAME
/// ```
///
/// The two readers ask different questions of it because the two names are
/// shaped differently, and that difference is the whole point. `?key=` is
/// written bare; an environment variable is written `CURSOR_API_KEY`, prefixed
/// by whoever owns it. So a query name matches whole and an environment name
/// matches on what it ENDS with — the last words are the ones that say what the
/// value is.
///
/// **Trailing, and never anywhere in the name.** `SSH_AUTH_SOCK` is a socket
/// path, and a rule that found `auth` in the middle of a name would take it
/// away from every worker that needs it. `SSH_KEY_PATH` and `GITHUB_TOKEN_FILE`
/// are the same case: a path to a secret is not a secret, and both are named by
/// what they end with.
enum CredentialShapedName {

    /// The names that ARE a credential, once lowercased and stripped of `-`,
    /// `_` and `.`. Whole-name equality only: `max_tokens` contains `token`
    /// and `api-version` prefixes `api-`, and both must keep loading.
    ///
    /// Adding a name here closes the same door in both readers at once, which
    /// is the reason the set lives in its own type rather than beside either of
    /// them. `ASharedVocabularyDecidesBothReadersTests` asserts that rather
    /// than describing it.
    static let names: Set<String> = [
        "key", "apikey", "xapikey", "accesskey", "secretkey", "subscriptionkey",
        "token", "accesstoken", "refreshtoken", "idtoken", "authtoken",
        "sastoken", "securitytoken", "xamzsecuritytoken",
        "auth", "authorization",
        "secret", "clientsecret", "password", "passwd", "pwd",
        "credential", "credentials", "xamzcredential",
        "sig", "signature", "xamzsignature",
    ]

    /// The separators a name is written with, and the ones `normalized` drops.
    /// A query parameter is spelled `api-key`, `api_key` or `api.key` by
    /// different gateways and all three are one name.
    private static let separators: Set<Character> = ["-", "_", "."]

    /// The one normalisation, so both readers compare like with like.
    static func normalized(_ name: String) -> String {
        name.lowercased().filter { !separators.contains($0) }
    }

    /// A URL query parameter name that IS a credential (ADR 008 clause 6).
    static func isACredentialQueryName(_ name: String) -> Bool {
        names.contains(normalized(name))
    }

    /// An environment variable name that says it carries a secret.
    ///
    /// The whole name first — `API_KEY` is `apikey` — and then every part of it
    /// after a separator, so `CURSOR_API_KEY` is caught by `API_KEY` and
    /// `ANTHROPIC_AUTH_TOKEN` by `AUTH_TOKEN`. Nothing is matched as a
    /// substring: `CLAUDE_CODE_MAX_OUTPUT_TOKENS` ends in `tokens`, which is
    /// not `token` and is not a credential.
    static func isACredentialEnvironmentName(_ name: String) -> Bool {
        var part = Substring(name)
        while true {
            if names.contains(normalized(String(part))) { return true }
            guard let separator = part.firstIndex(where: { separators.contains($0) })
            else { return false }
            part = part[part.index(after: separator)...]
        }
    }

    /// The fix, in the words the row's author needs to make it.
    ///
    /// A refusal that names the fault and not the route is a refusal that sends
    /// the reader hunting — and this reader has just been told the route they
    /// took does not work, which is the worst moment to be given only half an
    /// answer.
    static func theCredentialPair(naming key: String) -> String {
        """
        the value belongs in the .env file beside this configuration; \
        the row names it with credential = "env:\(key)", and adds \
        credential_env = "\(key)" only to name the variable the worker receives it in
        """
    }
}
