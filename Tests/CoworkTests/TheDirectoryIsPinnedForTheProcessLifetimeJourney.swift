//: @use-case:credential.source.the_directory_is_pinned_for_the_process_lifetime
import Foundation
import Testing

/// The journey for
/// `credential.source.the_directory_is_pinned_for_the_process_lifetime`.
///
/// Clause 10, and round two's finding 1: `O_NOFOLLOW` guards only the LAST
/// component. An intermediate directory swapped for a symlink redirects cowork
/// to a different, perfectly valid, owner-0600 `.env`. So the directory is
/// acquired once by the walk, held for the process lifetime with `O_CLOEXEC`,
/// and `.env` is opened with `openat` relative to that same descriptor.
///
/// ```
///   THE DESCRIPTOR IS THE DIRECTORY, and the pathname is not
///     a FRESH directory at the same pathname does NOT reach a running
///     cowork — it goes on reading the one it verified. Clause 12's second
///     recovery rule is exactly this: an exposed directory is recovered by
///     replacing it AND RESTARTING, because nothing short of a restart earns
///     a new trust observation
///
///   AND ITS TRUST IS RE-ESTABLISHED AT EVERY RESOLUTION
///     step 0 of the ordered partition. A directory loosened while cowork
///     serves answers `untrusted` on the next resolution — which catches the
///     careless case, and clause 12 says plainly that it cannot catch the
///     deliberate one
/// ```
@Suite
struct TheDirectoryIsPinnedForTheProcessLifetimeJourney {
    private let stage: JourneyStage
    private let endpoint: StubEndpoint

    /// What the REPLACEMENT directory's `.env` holds. If this value ever travels,
    /// a rename reached a running cowork.
    private static let afterTheSwap = "sk-red-REPLACEMENT-DIRECTORY-032f"

    init() throws {
        stage = try JourneyStage()
        endpoint = try StubEndpoint(stage, named: "pinned",
                                    replying: completionResponse(
                                        saying: CredentialPayload.answer))
        try endpoint.start()
    }

    /// A station in a directory of its own, with the RECORDS kept outside it.
    ///
    /// Outside deliberately: this journey renames the configuration directory
    /// out from under a running cowork, and a records root inside it would move
    /// too — so a dispatch could fail for a reason about the store rather than
    /// about the credential file.
    private func station(holding value: String) throws -> (environment: [String: String],
                                                           directory: URL) {
        let directory = stage.root.appendingPathComponent("station")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o755])
        try """
        [provider.omlx]
        base_url = "http://127.0.0.1:\(endpoint.port)"
        kind = "openai_compatible"
        credential = "env:\(CredentialPayload.reference)"
        """.write(to: directory.appendingPathComponent("config.toml"), atomically: true,
                  encoding: .utf8)
        guard FileManager.default.createFile(
            atPath: directory.appendingPathComponent(".env").path,
            contents: Data("\(CredentialPayload.reference)=\(value)\n".utf8),
            attributes: [.posixPermissions: 0o600]) else {
            throw CredentialStagingFault.couldNotPlant(directory.path)
        }
        return ([
            "COWORK_CONFIG": directory.appendingPathComponent("config.toml").path,
            "COWORK_RECORDS": stage.root.appendingPathComponent("dispatches").path,
        ], directory)
    }

    @Test func `a fresh directory at the same pathname does not reach a running cowork`() throws {
        #expect(canaryIsAbsent)
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")
        let station = try self.station(holding: CredentialPayload.fromFile)

        var trouble: Error?
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in
                do {
                    // The whole directory is moved aside and a brand-new one,
                    // impeccable in every way, is put at the same pathname.
                    try FileManager.default.moveItem(
                        at: station.directory,
                        to: self.stage.root.appendingPathComponent("station-moved-aside"))
                    _ = try self.station(holding: Self.afterTheSwap)
                } catch { trouble = error }
                return .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": CredentialPayload.task,
                                                 "backend": "omlx/qwen",
                                                 "workspace": NSNull()])
            },
            { replies in .call(id: 3, "dispatch_wait", ["id": identifier(replies[2]),
                                               "timeout_seconds": 20]) },
        ], environment: station.environment)

        #expect(trouble == nil, "the swap could not be staged: \(String(describing: trouble))")
        #expect(replies[2]?.isError == false, """
        the dispatch was refused after the directory was replaced. Cowork holds the descriptor \
        it verified, so a rename underneath it changes a NAME and not the object it reads: \
        \(replies[2]?.text.prefix(400) ?? "no reply")
        """)
        #expect(endpoint.received.contains("Bearer \(CredentialPayload.fromFile)\r\n"), """
        the value that travelled did not come from the directory cowork verified at start-up: \
        \(endpoint.request.summary)
        """)
        #expect(!endpoint.received.contains(Self.afterTheSwap), """
        A DIRECTORY PUT AT THE SAME PATHNAME REACHED A RUNNING COWORK. That is the whole reason \
        the descriptor is held: re-resolving the pathname is what lets somebody choose which \
        directory the name means: \(endpoint.request.summary)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `the directory's trust is re-established at every resolution`() throws {
        // Step 0 of the ordered partition. The directory was impeccable when
        // cowork started, and its write bit is opened up while cowork serves.
        #expect(canaryIsAbsent)
        let station = try self.station(holding: CredentialPayload.fromFile)

        #expect(try handshakeAnswered(in: station.environment),
                "the good station did not even start cowork")

        var trouble: Error?
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in
                do {
                    try FileManager.default.setAttributes([.posixPermissions: 0o777],
                                                          ofItemAtPath: station.directory.path)
                } catch { trouble = error }
                return .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": CredentialPayload.task,
                                                 "backend": "omlx/qwen",
                                                 "workspace": NSNull()])
            },
        ], environment: station.environment)
        let answer = replies[2] ?? [:]

        #expect(trouble == nil, "\(String(describing: trouble))")
        #expect(outcomesNamed(in: answer.text) == [CredentialSource.untrusted], """
        a credential was resolved through a directory any account can now create, rename and \
        delete entries in. The predicate is checked at start-up AND before every resolution, \
        because write authority on the directory decides which inode `.env` denotes: \
        \(answer.text.prefix(400))
        """)
        #expect(!endpoint.received.contains(CredentialPayload.fromFile),
                "\(endpoint.request.summary)")
        #expect(canaryIsAbsent)
    }

    @Test func `step 0 answers before step 1, so an exposed directory is untrusted not absent`()
        throws {
        // THE DISCRIMINATOR BETWEEN STEP 0 AND STEP 1, and the arm above cannot
        // be it: with a valid `.env` present, a build that skipped step 0 and
        // checked only the FILE's directory later would still reach `untrusted`
        // by another route.
        //
        // Here the directory is exposed AND `.env` is gone. Step 0 —
        // re-establish the pinned directory's trust — answers `untrusted`. A
        // build that started at step 1 finds no entry and answers `absent`,
        // which is the false statement this whole ADR exists to stop: the
        // directory is not to be trusted, and that is not the same as the key
        // never having been set.
        #expect(canaryIsAbsent)
        let station = try self.station(holding: CredentialPayload.fromFile)

        #expect(try handshakeAnswered(in: station.environment),
                "the good station did not even start cowork")

        var trouble: Error?
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in
                do {
                    try FileManager.default.removeItem(
                        at: station.directory.appendingPathComponent(".env"))
                    try FileManager.default.setAttributes([.posixPermissions: 0o777],
                                                          ofItemAtPath: station.directory.path)
                } catch { trouble = error }
                return .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": CredentialPayload.task,
                                                 "backend": "omlx/qwen",
                                                 "workspace": NSNull()])
            },
        ], environment: station.environment)
        let answer = replies[2] ?? [:]

        #expect(trouble == nil, "\(String(describing: trouble))")
        #expect(outcomesNamed(in: answer.text) == [CredentialSource.untrusted], """
        the directory is one any account can now write and `.env` is gone, and cowork answered \
        \(outcomesNamed(in: answer.text)). The pinned directory's trust is step 0 and the entry \
        is step 1 — answering `absent` here reports a namespace nobody can trust as a key \
        nobody set: \(answer.text.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end credential.source.the_directory_is_pinned_for_the_process_lifetime
