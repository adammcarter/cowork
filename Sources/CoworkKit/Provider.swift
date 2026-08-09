/// A model reachable over HTTP: a host, a dialect, and a pointer to a
/// credential. There is no executable and no argv — cowork drives the turn
/// loop itself rather than handing the work to a CLI (ADR 003, ADR 008).
public struct Provider: Equatable, Sendable {

    /// The request shape. A shape owns its authentication and its resource
    /// path together, because those travel as one — taking them from
    /// different rows is how a configuration ends up authenticating one way
    /// and addressing another.
    public enum Dialect: String, Equatable, Sendable {
        case openAICompatible = "openai_compatible"
        case anthropic

        /// Where this shape's chat lives, when a row does not say.
        var defaultChatPath: String? {
            switch self {
            case .openAICompatible: "v1/chat/completions"
            // Deliberately none. The Anthropic shape's path is not the default
            // for the *file*, so a row on this dialect that omits it is a row
            // that would address the wrong resource — and should say so
            // rather than be quietly given one.
            case .anthropic: nil
            }
        }

        /// Where this shape lists its models. No row declares it: every provider
        /// measured speaks the same convention, and a field nobody would ever
        /// set is a field that only adds ways to be wrong.
        ///
        /// `nil` on the Anthropic shape for the reason its chat path is nil —
        /// a guess that addressed the wrong resource silently would be worse
        /// than a row that says it cannot be listed.
        var defaultModelsPath: String? {
            switch self {
            case .openAICompatible: "v1/models"
            case .anthropic: nil
            }
        }

        public init?(configValue: String) {
            self.init(rawValue: configValue)
        }
    }

    public let baseURL: String
    public let dialect: Dialect
    public let chatPath: String?
    /// A pointer, never the secret. `nil` where none is needed — a local
    /// server with no authentication needs none, and a row naming a credential
    /// it does not need is a secret travelling for no reason.
    public let credential: CredentialReference?

    /// Where this row's models are listed, or `nil` where nothing declared one
    /// and the dialect has none of its own.
    public let modelsPath: String?

    public init(
        baseURL: String,
        dialect: Dialect = .openAICompatible,
        chatPath: String? = nil,
        modelsPath: String? = nil,
        credential: CredentialReference? = nil
    ) {
        self.baseURL = baseURL
        self.dialect = dialect
        // A declared path wins; otherwise the shape's own, which may be none.
        self.chatPath = chatPath ?? dialect.defaultChatPath
        self.modelsPath = modelsPath ?? dialect.defaultModelsPath
        self.credential = credential
    }

    /// The credential this provider will actually use, resolved now.
    ///
    /// Called at the last responsible moment rather than at load (ADR 006
    /// clause 3), and refusing rather than proceeding when the reference names
    /// nothing — clause 9 keeps absence and rejection apart, because "you never
    /// set this" and "the provider said no" need different fixes.
    public func resolvedCredential(from credentials: some Credentials) throws(Unusable) -> String? {
        guard let credential else { return nil }
        let resolved: String?
        do {
            resolved = try credentials.value(of: credential)
        } catch {
            // A SOURCE FAULT IS NEVER AN ABSENT CREDENTIAL (ADR 032 clause 14).
            // This is the seam the whole ADR turns on: a key that is present on
            // disk and merely unreachable used to be reported by cowork, in
            // cowork's own words, as missing.
            throw Unusable.credentialUnusable(reference: credential, fault: error)
        }
        guard let resolved else {
            throw Unusable.credentialMissing(reference: credential)
        }
        return resolved
    }

    /// Why this provider cannot be used. Never carries a resolved value:
    /// diagnostics are one of the sinks a secret may not enter (ADR 006
    /// clause 4).
    public enum Unusable: Error, Equatable, Sendable {
        /// The reference names nothing, in any source. Absence, and absence
        /// alone.
        case credentialMissing(reference: CredentialReference)
        /// A source cowork could not read, could not trust, or could not parse.
        /// A different statement and a different fix: the key is on the machine
        /// and cowork could not use it.
        case credentialUnusable(reference: CredentialReference, fault: CredentialFault)
    }
}
