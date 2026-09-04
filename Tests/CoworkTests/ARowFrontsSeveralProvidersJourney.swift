//: @use-case:dispatch.configuration.a_row_fronts_several_providers
import Foundation
import Testing

/// One harness fronting two providers, driven through the real binary.
///
/// The unit suite proves the rules against a stubbed spawn. This proves the
/// PRODUCT: a `.env` beside the configuration holding two fake keys, a row
/// shaped like the owner's opencode row, and a worker that writes down the
/// environment it was actually born with. What each dispatch was handed is then
/// read rather than argued.
///
/// The claim is least privilege, and least privilege is only visible with two
/// keys on the machine at once — a journey with one key could not tell "the
/// right key arrived" from "the only key arrived".
@Suite
struct ARowFrontsSeveralProvidersJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// Obviously fake, and distinguishable from each other at a glance.
    private static let alphaSecret = "sk-fake-alpha-3f7c11d9e2"
    private static let betaSecret = "sk-fake-beta-88a04c6b5e"

    /// A worker that says which of the two keys it can see, and echoes the one
    /// it was given so the transcript has a secret in it to redact.
    private static let worker = """
    printf 'ALPHA=[%s]\\n' "${ALPHA_API_KEY:-}"
    printf 'BETA=[%s]\\n' "${BETA_API_KEY:-}"
    exit 0
    """

    /// The stage: two providers with keys in a `.env` cowork reads for itself,
    /// and one row fronting both.
    private func station() throws -> [String: String] {
        let script = try stage.script("opencode", Self.worker)
        let environment = try stage.configured("""
        [provider.alpha]
        kind       = "openai_compatible"
        base_url   = "https://alpha.example.invalid"
        credential = "env:ALPHA_API_KEY"

        [provider.beta]
        kind       = "openai_compatible"
        base_url   = "https://beta.example.invalid"
        credential = "env:BETA_API_KEY"

        [cli.opencode]
        executable = "/bin/sh"
        args = ["\(script)", "{task}"]
        task_delivery = "argv"
        model_args = ["--model", "{model}"]
        providers = ["alpha", "beta"]

        """)
        // Beside the configuration, which is where cowork looks — and 0600,
        // because the reader refuses a credential file anybody else can read.
        let file = URL(fileURLWithPath: try #require(environment["COWORK_CONFIG"]))
            .deletingLastPathComponent().appendingPathComponent(".env")
        try """
        ALPHA_API_KEY=\(Self.alphaSecret)
        BETA_API_KEY=\(Self.betaSecret)
        """.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600],
                                              ofItemAtPath: file.path)
        return environment
    }

    private func said(_ text: String) -> String { spokenOnStdout(text) }

    @Test func `each provider's worker holds exactly its own key`() throws {
        let environment = try station()

        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "backend_list", ["backend": "opencode"]) },
            { _ in .call(id: 3, "dispatch_start",
                         ["intent": "the alpha half", "task": "say which keys you hold",
                          "backend": "opencode/alpha/big-model", "workspace": NSNull()]) },
            { replies in .call(id: 4, "dispatch_wait",
                               ["id": dispatched(replies, at: 3), "timeout_seconds": 20]) },
            { replies in .call(id: 5, "dispatch_status", ["id": dispatched(replies, at: 3)]) },
            { _ in .call(id: 6, "dispatch_start",
                         ["intent": "the beta half", "task": "say which keys you hold",
                          "backend": "opencode/beta/small-model", "workspace": NSNull()]) },
            { replies in .call(id: 7, "dispatch_wait",
                               ["id": dispatched(replies, at: 6), "timeout_seconds": 20]) },
            { replies in .call(id: 8, "dispatch_status", ["id": dispatched(replies, at: 6)]) },
            { _ in .call(id: 9, "dispatch_start",
                         ["intent": "a provider nobody fronts",
                          "task": "say which keys you hold",
                          "backend": "opencode/gamma/any", "workspace": NSNull()]) },
            { _ in .call(id: 10, "dispatch_start",
                         ["intent": "no provider at all", "task": "say which keys you hold",
                          "backend": "opencode", "workspace": NSNull()]) },
        ], environment: environment)

        // 1 · The listing says what the row fronts, before anybody names one.
        let listed = try #require(replies[2]).text
        #expect(listed.contains("providers: alpha, beta"),
                "backend_list did not say which providers the row fronts: \(listed)")

        // 2 · ALPHA's worker holds alpha's key and nothing else. The value is
        //     redacted out of the transcript, so what is read is the SHAPE:
        //     alpha's slot filled, beta's slot empty.
        let alpha = said(try #require(replies[5]).text)
        #expect(!alpha.contains(Self.alphaSecret),
                "the value cowork resolved was echoed back: \(alpha)")
        #expect(!alpha.contains(Self.betaSecret))
        #expect(alpha.contains("BETA=[]"),
                "the other provider's key was in this worker's environment: \(alpha)")
        #expect(!alpha.contains("ALPHA=[]"),
                "the named provider's key never arrived: \(alpha)")

        // 3 · And BETA's the mirror image, which is what makes 2 about least
        //     privilege rather than about one key happening to be set.
        let beta = said(try #require(replies[8]).text)
        #expect(!beta.contains(Self.betaSecret))
        #expect(beta.contains("ALPHA=[]"),
                "the other provider's key was in this worker's environment: \(beta)")
        #expect(!beta.contains("BETA=[]"), "the named provider's key never arrived: \(beta)")

        // 4 · A provider the row does not front is refused BY NAME, naming the
        //     ones it does — and nothing is started.
        let unfronted = try #require(replies[9])
        #expect(unfronted.isError, "a provider nobody fronts was dispatched: \(unfronted.text)")
        #expect(unfronted.text.contains("dispatch.provider_not_fronted"))
        #expect(unfronted.text.contains("alpha, beta"),
                "the refusal did not name what the row does front: \(unfronted.text)")

        // 5 · And a bare dispatch, which has no provider to pick.
        let bare = try #require(replies[10])
        #expect(bare.isError, "a bare dispatch to a fronting row ran: \(bare.text)")
        #expect(bare.text.contains("dispatch.provider_required"))
        #expect(bare.text.contains("alpha, beta"))
    }
}
//: @use-case:end dispatch.configuration.a_row_fronts_several_providers
