@testable import CoworkKit
import Foundation
import Testing

/// The rule between one bounded HTTP observation and one capability row.
///
/// The probe is substituted here because this suite owns vocabulary and
/// ordering, not sockets. Journeys own the real request, timeout and redirect
/// behaviour.
@Suite
struct ACapabilityProbeBecomesReachabilityTests {
    private func configuration(_ rows: String) throws -> Configuration {
        try Configuration.read(source: rows)
    }

    /// `kind` is a parameter rather than something a caller writes into `body`,
    /// because it is REQUIRED on every provider row (ADR 008 clause 8) and a
    /// helper that let it arrive twice would produce a TOML redefinition error
    /// rather than the reachability answer the test is about.
    private func provider(kind: String = "openai_compatible", _ body: String = "") -> String {
        """
        [provider.served]
        base_url = "http://127.0.0.1:54321"
        kind = "\(kind)"
        \(body)
        """
    }

    private func answer(
        _ configuration: Configuration,
        credentials: some Credentials = EnvironmentCredentials(environment: [:]),
        probe: ProbeSpy,
        narrowedTo backend: String? = nil
    ) async throws -> RenderedCapabilities {
        let text = try await Capabilities(configuration: configuration) { provider, credential in
            probe.ask(provider, credential: credential)
        }.rendered(narrowedTo: backend, credentials: credentials)
        return RenderedCapabilities(text)
    }

    @Test func `an HTTP redirect is reachable and carries its status verbatim`() async throws {
        let probe = ProbeSpy(.init(status: 307, body: Data("REMOTE-BODY".utf8),
                                   oversize: false, faultCode: nil))
        let rendered = try await answer(try configuration(provider()), probe: probe)
        let row = try #require(rendered.row("served"))

        try #require(row["reachability"] == "reachable", "\(row.fields)")
        #expect(row["reachability-http"] == "307")
        #expect(row["reachability-basis"] == "live_probe")
        #expect(isUTCInstant(row["reachability-observed-at"]))
        #expect(!rendered.raw.contains("REMOTE-BODY"))
    }

    @Test func `a status outranks a later receive cancellation`() async throws {
        let probe = ProbeSpy(.init(status: 207, body: Data(), oversize: true,
                                   faultCode: NSURLErrorCancelled))
        let rendered = try await answer(try configuration(provider()), probe: probe)
        let row = try #require(rendered.row("served"))

        try #require(row["reachability"] == "reachable", "\(row.fields)")
        #expect(row["reachability-http"] == "207")
        #expect(row["reachability-fault"] == nil)
    }

    @Test(arguments: [
        (NSURLErrorNetworkConnectionLost, "connection_lost"),
        (NSURLErrorCannotFindHost, "host_not_found"),
        (NSURLErrorDNSLookupFailed, "host_not_found"),
        (NSURLErrorTimedOut, "timeout"),
        (NSURLErrorSecureConnectionFailed, "transport_fault"),
    ])
    func `maps a transport stop into the closed vocabulary`(code: Int, word: String) async throws {
        let probe = ProbeSpy(.init(status: nil, body: Data(), oversize: false, faultCode: code))
        let rendered = try await answer(try configuration(provider()), probe: probe)
        let row = try #require(rendered.row("served"))

        try #require(row["reachability"] == "unreachable", "\(code): \(row.fields)")
        #expect(row["reachability-fault"] == word)
        #expect(row["reachability-http"] == nil)
        #expect(row["reachability-basis"] == "live_probe")
        #expect(isUTCInstant(row["reachability-observed-at"]))
    }

    @Test func `cowork abandoning its receive is not blamed on the endpoint`() async throws {
        let probe = ProbeSpy(.init(status: nil, body: Data(), oversize: false,
                                   faultCode: NSURLErrorCancelled))
        let rendered = try await answer(try configuration(provider()), probe: probe)
        let row = try #require(rendered.row("served"))

        try #require(row["reachability"] == "not_probed", "\(row.fields)")
        #expect(row["reachability-fault"] == "probe_abandoned")
        #expect(row["reachability-http"] == nil)
        #expect(row["reachability-basis"] == nil)
        #expect(row["reachability-observed-at"] == nil)
    }

    @Test func `a missing credential names the reference and asks no endpoint`() async throws {
        let credentials = CredentialSpy(.missing)
        let probe = ProbeSpy(.init(status: 200, body: Data(), oversize: false, faultCode: nil))
        let rendered = try await answer(
            try configuration(provider(#"credential = "env:CAPABILITY_MISSING_KEY""#)),
            credentials: credentials, probe: probe)
        let row = try #require(rendered.row("served"))

        try #require(row["reachability"] == "not_probed", "\(row.fields)")
        #expect(row["reachability-fault"] == "credential_missing")
        #expect(row["reachability-fault-value"] == "env:CAPABILITY_MISSING_KEY")
        #expect(row["reachability-http"] == nil)
        #expect(row["reachability-basis"] == nil)
        #expect(row["reachability-observed-at"] == nil)
        #expect(credentials.references == ["CAPABILITY_MISSING_KEY"])
        #expect(probe.count == 0)
    }

    @Test func `an unusable credential source stays apart from an absent one`() async throws {
        let credentials = CredentialSpy(.fault(.unavailable("fixture cannot be read")))
        let probe = ProbeSpy(.init(status: 200, body: Data(), oversize: false, faultCode: nil))
        let rendered = try await answer(
            try configuration(provider(#"credential = "env:CAPABILITY_UNUSABLE_KEY""#)),
            credentials: credentials, probe: probe)
        let row = try #require(rendered.row("served"))

        try #require(row["reachability"] == "not_probed", "\(row.fields)")
        #expect(row["reachability-fault"] == "credential_unusable")
        #expect(row["reachability-fault-value"] == "env:CAPABILITY_UNUSABLE_KEY")
        #expect(row["reachability-basis"] == nil)
        #expect(probe.count == 0)
    }

    @Test func `a dialect with no models path performs no outbound work`() async throws {
        let credentials = CredentialSpy(.byName)
        let probe = ProbeSpy(.init(status: 200, body: Data(), oversize: false, faultCode: nil))
        let rendered = try await answer(
            try configuration(provider(kind: "anthropic", """
            credential = "env:CAPABILITY_UNUSED_KEY"
            """)), credentials: credentials, probe: probe)
        let row = try #require(rendered.row("served"))

        try #require(row["reachability"] == "not_probed", "\(row.fields)")
        #expect(row["reachability-fault"] == "no_models_path")
        #expect(row["reachability-basis"] == nil)
        #expect(credentials.references.isEmpty)
        #expect(probe.count == 0)
    }

    @Test func `CLI rows never consult credentials or the probe seam`() async throws {
        let credentials = CredentialSpy(.byName)
        let probe = ProbeSpy(.init(status: 200, body: Data(), oversize: false, faultCode: nil))
        let rendered = try await answer(try configuration("""
        [cli.accepted]
        executable = "/bin/sh"
        args = ["{task}"]
        task_delivery = "argv"

        [cli.rejected]
        executable = "/bin/sh"
        args = ["true"]
        task_delivery = "stdin_json_stream_user"
        """), credentials: credentials, probe: probe)

        #expect(rendered.row("accepted")?["reachability"] == "not_applicable")
        #expect(rendered.row("rejected")?["reachability"] == "not_applicable")
        #expect(credentials.references.isEmpty)
        #expect(probe.count == 0)
    }

    @Test func `narrowing resolves and probes only the named endpoint`() async throws {
        let credentials = CredentialSpy(.byName)
        let probe = ProbeSpy(.init(status: 200, body: Data(), oversize: false, faultCode: nil))
        let configuration = try configuration("""
        [provider.a]
        base_url = "http://127.0.0.1:51001"
        kind = "openai_compatible"
        credential = "env:CAPABILITY_KEY_A"

        [provider.b]
        base_url = "http://127.0.0.1:51002"
        kind = "openai_compatible"
        credential = "env:CAPABILITY_KEY_B"
        """)

        let rendered = try await answer(configuration, credentials: credentials,
                                        probe: probe, narrowedTo: "a")

        #expect(rendered.backends == ["a"])
        try #require(credentials.references == ["CAPABILITY_KEY_A"])
        #expect(probe.count == 1)
        #expect(probe.hosts == ["127.0.0.1:51001"])
    }

    @Test func `narrowing to a CLI row performs no endpoint work`() async throws {
        let credentials = CredentialSpy(.byName)
        let probe = ProbeSpy(.init(status: 200, body: Data(), oversize: false, faultCode: nil))
        let configuration = try configuration("""
        [cli.local]
        executable = "/bin/sh"
        args = ["{task}"]
        task_delivery = "argv"

        [provider.remote]
        base_url = "http://127.0.0.1:51003"
        kind = "openai_compatible"
        credential = "env:CAPABILITY_REMOTE_KEY"
        """)

        let rendered = try await answer(configuration, credentials: credentials,
                                        probe: probe, narrowedTo: "local")

        #expect(rendered.backends == ["local"])
        #expect(credentials.references.isEmpty)
        #expect(probe.count == 0)
    }

    @Test func `an unknown narrowing is refused before any endpoint work`() async throws {
        let credentials = CredentialSpy(.byName)
        let probe = ProbeSpy(.init(status: 200, body: Data(), oversize: false, faultCode: nil))
        let configuration = try configuration(provider(#"credential = "env:CAPABILITY_KEY""#))

        do {
            _ = try await answer(configuration, credentials: credentials,
                                 probe: probe, narrowedTo: "typo")
            Issue.record("an unknown backend was answered instead of refused")
        } catch let refusal as Capabilities.Refused {
            #expect(refusal == .unknownBackend(named: "typo", configured: ["served"]))
        }
        #expect(credentials.references.isEmpty)
        #expect(probe.count == 0)
    }
}

private struct RenderedCapabilities {
    let raw: String
    let rows: [RenderedCapabilityRow]

    init(_ raw: String) {
        self.raw = raw
        rows = raw.components(separatedBy: "\n\n").compactMap { block in
            var fields: [String: String] = [:]
            for line in block.split(separator: "\n") {
                guard let colon = line.firstIndex(of: ":") else { continue }
                let key = String(line[..<colon])
                var value = String(line[line.index(after: colon)...])
                if value.hasPrefix(" ") { value.removeFirst() }
                fields[key] = value
            }
            return fields["backend-id"] == nil ? nil : RenderedCapabilityRow(fields: fields)
        }
    }

    var backends: [String] { rows.compactMap { $0["backend-id"] } }
    func row(_ backend: String) -> RenderedCapabilityRow? {
        rows.first { $0["backend-id"] == backend }
    }
}

private struct RenderedCapabilityRow {
    let fields: [String: String]
    subscript(_ key: String) -> String? { fields[key] }
}

private final class ProbeSpy: @unchecked Sendable {
    private let lock = NSLock()
    private let result: EndpointRelay.Received
    private var asked: [(host: String, credential: String?)] = []

    init(_ result: EndpointRelay.Received) { self.result = result }

    func ask(_ provider: Provider, credential: String?) -> EndpointRelay.Received {
        let host = URLComponents(string: provider.baseURL).map {
            ($0.host ?? "") + ($0.port.map { ":\($0)" } ?? "")
        } ?? ""
        lock.withLock { asked.append((host, credential)) }
        return result
    }

    var count: Int { lock.withLock { asked.count } }
    var hosts: [String] { lock.withLock { asked.map(\.host) } }
}

private final class CredentialSpy: Credentials, @unchecked Sendable {
    enum Reply: Sendable {
        case missing
        case byName
        case fault(CredentialFault)
    }

    private let lock = NSLock()
    private let reply: Reply
    private var asked: [String] = []

    init(_ reply: Reply) { self.reply = reply }

    func value(of reference: CredentialReference) throws(CredentialFault) -> String? {
        lock.withLock { asked.append(reference.name) }
        switch reply {
        case .missing: return nil
        case .byName: return "secret-for-\(reference.name)"
        case let .fault(error): throw error
        }
    }

    var references: [String] { lock.withLock { asked } }
}

private func isUTCInstant(_ value: String?) -> Bool {
    guard let value, value.hasSuffix("Z") else { return false }
    let formatter = ISO8601DateFormatter()
    if formatter.date(from: value) != nil { return true }
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.date(from: value) != nil
}
