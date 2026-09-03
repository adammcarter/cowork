import Foundation

/// What each configured endpoint SAYS it offers.
///
/// The distinction the whole type turns on: a listing is what a service
/// catalogues, never what this machine can run. Measured 2026-08-09 by
/// dispatching for real — a model the gateway lists can still fail because the
/// login is not entitled to it, because the account has no credit, or because
/// no key for it exists here. None of that is visible to `/v1/models`, so the
/// word rendered is `catalogue` and nothing here ever upgrades it.
///
/// `capabilities` uses the same read-only request to observe whether an endpoint
/// answers, then discards its body. This tool makes the distinct, stronger claim
/// that a complete, valid listing is what the endpoint says it offers.
public struct Catalogue: Sendable {

    /// What one row came to.
    public enum Listing: String, Sendable {
        /// Asked, and the source answered with a listing cowork could read as
        /// one: exact identifiers, and whatever the source said about how each
        /// may be run.
        case catalogue
        /// Asked, and it did not answer with one. The fault says which stop.
        case unavailable
        /// Asked, the program answered, and COWORK DID NOT PARSE IT.
        ///
        /// The word exists because the alternatives are both lies. Three
        /// programs on one machine print three shapes — a bulleted list,
        /// `id - description` pairs, a markdown table — and cowork holds a rule
        /// about none of them, on purpose: a row that could declare a separator
        /// or a marker to strip would be configuration authoring how an answer
        /// is read, which is one step from authoring the answer. Guessing
        /// instead is worse, because a caller pastes what they read straight
        /// into `dispatch` and a WRONG identifier sends them at a model that
        /// does not exist while cowork says it does.
        ///
        /// So the lines come back as the program's own, under `printed-line`
        /// rather than `model-id`, and a reader is never left guessing whether
        /// they hold an identifier or a sentence.
        case transcribed
        /// Says what cowork DID — it did not ask — and deliberately not that
        /// the program has nothing to offer. A row reaches this by declaring no
        /// `[cli.<name>.models]` table at all, or by having been refused at
        /// load, in which case there is no program for cowork to run.
        case notQueried = "not_queried"
    }

    /// Why a listing did not happen, in cowork's OWN words.
    ///
    /// Closed, and never a response body, header or URL. A hostile endpoint
    /// sees the credential cowork sent it and can reflect it straight back, so
    /// anything it wrote is a sink a secret may re-enter through.
    public enum Fault: String, Sendable {
        /// The reference names nothing, in any source. "You never set this."
        case credentialMissing = "credential_missing"
        /// A source cowork could not read, trust or parse. A different fix:
        /// the key is on the machine and cowork could not use it.
        case credentialUnusable = "credential_unusable"
        case noModelsPath = "no_models_path"
        case httpStatus = "http_status"
        /// What came back is not the format the source names — an HTTP body
        /// that is not a listing, a reply cowork could not read, or output that
        /// is not valid UTF-8. One word, because they are one fix: whatever
        /// answered is not something cowork can read as a listing.
        case malformedBody = "malformed_body"
        /// COWORK COULD NOT START THE PROGRAM. Its own word, and neither
        /// `command_failed` (which says a program ran and ended badly) nor
        /// `no_answer` (which says one ran and never answered): nothing ran,
        /// and the fix is about the file at the row's pathname rather than
        /// about anything the program does.
        case notStarted = "not_started"
        /// It ran and ENDED WITHOUT SUCCEEDING — a non-zero exit, or a signal.
        /// The detail is the ending in cowork's own words. A program that says
        /// its own run failed has not given cowork a listing, whatever it
        /// printed on the way, and rendering that output would be cowork
        /// overruling the program about its own success.
        case commandFailed = "command_failed"
        /// It ran, it did not fail, and the answer cowork asked for never came:
        /// the conversation ended, the channel closed mid-reply, or the reply
        /// carried an error object. Distinct from `timeout` on purpose — cowork
        /// OBSERVED this stop, and waiting out a bound it had already passed
        /// would report a fact it knew as one it did not.
        case noAnswer = "no_answer"
        /// The body said there are more pages. This build does not follow them
        /// and will not call a first page the catalogue.
        case incompleteListing = "incomplete_listing"
        /// COWORK'S rendering policy refused an identifier. Deliberately not
        /// `malformed_body`: the response can be perfectly valid JSON carrying
        /// a perfectly legal id, and blaming the provider for cowork's own rule
        /// would state something cowork has not established.
        case identifierNotRenderable = "identifier_not_renderable"
        /// What was coming back crossed the bound cowork reads under, and
        /// cowork stopped its own receive — an HTTP body past the ingress
        /// bound, or a program past `ModelsBound.outputBytes`. Its own word,
        /// because the cancellation that follows is cowork's and reporting it
        /// as a transport fault, or as the program failing, names the wrong
        /// actor. A FAULT and never a truncation: a listing cut in the middle,
        /// rendered as an answer, is a caller told a model does not exist.
        case responseTooLarge = "response_too_large"
        case timeout
        case hostNotFound = "host_not_found"
        case connectionRefused = "connection_refused"
        case connectionLost = "connection_lost"
        case transportFault = "transport_fault"
    }

    /// One backend's answer.
    public struct Row: Sendable {
        public let backend: String
        public let listing: Listing
        public let fault: Fault?
        public let detail: String?
        /// What the source structurally identified. Empty for every listing
        /// that is not a `catalogue`.
        public let models: [ListedModel]
        /// Which model a bare dispatch to this backend runs, where the source
        /// says. A fact about the ROW rather than about any one model, so it
        /// lives in the head — and absent where nothing said, because a default
        /// cowork picked would be a claim nobody made.
        public let defaultModel: String?
        /// The program's own lines. Non-empty only for a `transcribed` listing.
        public let lines: [String]

        init(backend: String, listing: Listing, fault: Fault? = nil, detail: String? = nil,
             models: [ListedModel] = [], defaultModel: String? = nil, lines: [String] = []) {
            self.backend = backend
            self.listing = listing
            self.fault = fault
            self.detail = detail
            self.models = models
            self.defaultModel = defaultModel
            self.lines = lines
        }

        /// Everything about the row EXCEPT its models or its printed lines,
        /// with `count` standing for how many of them will actually appear
        /// beneath it.
        ///
        /// The count is rendered here rather than from `models.count` because
        /// the two can differ: the answer is bounded, and a count that
        /// disagreed with the lines under it would tell a caller a list is
        /// complete when what they can see is not.
        func head(showing count: Int) -> [Answer.Entry] {
            var lines: [Answer.Entry] = [.field("backend-id", .exact(backend)),
                                         .field("listing", .exact(listing.rawValue))]
            if let fault {
                // The word alone, so a caller can compare it for equality
                // against a closed vocabulary rather than parse English out of
                // it. Anything the word needs beside it — a status number, the
                // reference a credential fault is about — goes on its own line,
                // because "you never set this" is useless without saying WHICH,
                // and a fault word that sometimes carries a value and sometimes
                // does not is a word nobody can match on.
                lines.append(.field("listing-fault", .exact(fault.rawValue)))
                if let detail {
                    lines.append(.field("listing-fault-value", .exact(detail)))
                }
            }
            switch listing {
            case .catalogue:
                lines.append(.field("model-count", .count(count)))
                // AFTER the count and before the models, so a reader meets the
                // row's own facts before its list. Rendered even when the
                // budget showed no models: which model runs by default is
                // something cowork established, and dropping it because the
                // lines did not fit would lose a fact to a byte bound.
                if let defaultModel {
                    lines.append(.field("default-model-id", .exact(defaultModel)))
                }
            case .transcribed:
                // A DIFFERENT KEY from `model-count`, deliberately. A reader
                // who matched on `model-count` would otherwise be handed a
                // number of sentences and told it was a number of models.
                lines.append(.field("printed-line-count", .count(count)))
            case .unavailable, .notQueried:
                break
            }
            return lines
        }

        var text: String { rendering(atMost: Int.max).text }
        var answer: Answer { rendering(atMost: Int.max).answer }

        /// One model as the lines that describe it, kept together.
        ///
        /// A BLOCK rather than a line, because the qualifying lines belong to
        /// the identifier above them: a budget that cut between `model-id` and
        /// its efforts would attach them to the previous model, which is worse
        /// than dropping both.
        ///
        /// Every value on a line of its own, and that is the same promise
        /// `model-id` already makes — an effort is a value a caller feeds back
        /// into `dispatch`, so it is exact bytes rather than an item inside a
        /// separated list nobody can unambiguously split.
        private func block(for model: ListedModel) -> Answer {
            var lines: [Answer.Entry] = [.field("model-id", .exact(model.id))]
            if let effort = model.defaultEffort {
                lines.append(.field("model-default-effort", .exact(effort)))
            }
            // The efforts NEST under the model whose line they follow, in both
            // views. That is what the text's block already says — a budget that
            // cut between `model-id` and its efforts would attach them to the
            // previous model — and a structure that flattened them into one
            // list per backend would do exactly what the budget refuses to.
            lines.append(.repeated("model-effort",
                                   model.efforts.map { Answer.Scalar.exact($0) }))
            return Answer(lines)
        }

        /// This row inside a byte budget: every model's block whole, or none of
        /// it; every printed line whole, or none of it.
        ///
        /// The budget is spent against the SAME machinery that renders — each
        /// unit's own `Answer.text`, measured in the bytes it will occupy — so
        /// the count the head states and the blocks below it cannot come apart.
        func rendering(atMost budget: Int) -> (text: String, spent: Int, answer: Answer) {
            let units: [Answer]
            let key: String
            switch listing {
            case .catalogue:
                units = models.map(block(for:))
                key = "models"
            case .transcribed:
                // NOT put through the renderable rule: a transcript announces
                // itself as the program's own words under a key of its own, so
                // a hostile scalar is shown as a visible escape in the text —
                // and carried whole as data, because a member cannot forge a
                // field.
                units = lines.map { Answer([.field("printed-line", .escaped($0))]) }
                key = "printed-lines"
            case .unavailable, .notQueried:
                let answer = Answer(head(showing: 0))
                return (answer.text, answer.text.utf8.count, answer)
            }
            // How many fit is decided BEFORE the head is written, because the
            // head has to state that number and cannot be revised after it.
            var shown = 0
            var spent = Answer(head(showing: units.count)).text.utf8.count
            for unit in units {
                let text = "\n" + unit.text
                guard spent + text.utf8.count <= budget else { break }
                spent += text.utf8.count
                shown += 1
            }
            let answer = Answer(head(showing: shown)
                + [.list(key, Array(units.prefix(shown)), spacing: .line)])
            let text = answer.text
            return (text, text.utf8.count, answer)
        }
    }

    /// What one answer may render, in bytes.
    ///
    /// Thirty-two kilobytes, the number `list` already uses and for its reason —
    /// "small enough that a page is always an answer rather than a dump". The
    /// four reachable providers on this machine render 328 models in under
    /// 10 KB, so this bounds a hostile listing and never a real one.
    ///
    /// It does not PAGE. `list` can page because it has a cursor; adding one
    /// here would be a second mechanism for a tool whose real answers are a
    /// third of the budget. A row whose models do not fit keeps everything
    /// cowork established and loses only the lines, and the caller narrows with
    /// `backend` — an argument they already have — to read it in full.
    static let answerBytes = 32 * 1024

    private let configuration: Configuration
    private let ask: @Sendable (Provider, String?) async -> EndpointRelay.Received
    /// What one PROGRAM's listing may cost. Carried rather than reached for, so
    /// a test can prove the bound is what stopped a program instead of waiting
    /// twenty seconds to find out.
    private let programBytes: Int
    private let programWait: Duration

    public init(configuration: Configuration) {
        self.init(configuration: configuration) { provider, credential in
            switch EndpointRelay.modelsRequest(to: provider, credential: credential) {
            case let .request(request): await EndpointRelay.received(sending: request)
            case .unbuildable: EndpointRelay.Received(status: nil, body: Data(),
                                                     oversize: false, faultCode: nil)
            }
        }
    }

    /// The same, with the asking substituted — for tests that must prove a
    /// question was never asked at all.
    /// The ENDPOINT asking is a seam and the PROGRAM asking is not, which is a
    /// decision rather than an omission: a fake program is a real script at a
    /// real path, so the program path is tested through the spawn seam it
    /// actually uses. A substituted asker there would prove that cowork can
    /// call a closure.
    init(configuration: Configuration,
         ask: @escaping @Sendable (Provider, String?) async -> EndpointRelay.Received,
         programBytes: Int = ModelsBound.outputBytes,
         programWait: Duration = ModelsBound.wait) {
        self.configuration = configuration
        self.ask = ask
        self.programBytes = programBytes
        self.programWait = programWait
    }

    /// WHAT `backend_models` ANSWERS WITH, as data.
    ///
    /// **The efforts stay NESTED under the model they belong to**, exactly as
    /// the text's block does. Flattening them into one list per backend would
    /// undo the whole reason a model is a block: an effort belongs to the
    /// identifier above it, and a caller pasting `row/model` back needs to know
    /// which efforts that model takes rather than which the backend has
    /// anywhere.
    public static var schema: AnswerSchema {
        AnswerSchema([
            .init("backends", .list(AnswerSchema([
                .init("backend-id", .string, required: true),
                .init("listing", .string, required: true),
                .init("listing-fault", .string),
                .init("listing-fault-value", .string),
                .init("model-count", .number),
                .init("default-model-id", .string),
                .init("printed-line-count", .number),
                .init("models", .list(AnswerSchema([
                    .init("model-id", .string, required: true),
                    .init("model-default-effort", .string),
                    .init("model-effort", .strings),
                ]))),
                .init("printed-lines", .list(AnswerSchema([
                    .init("printed-line", .string, required: true),
                ]))),
            ])), required: true),
        ])
    }

    /// Every configured backend's listing, or exactly the one asked about.
    ///
    /// **Narrowing happens here, before anything reaches the network.** A call
    /// about one backend resolves one credential and opens one connection: any
    /// other order would let an unrelated endpoint observe and delay a question
    /// about a different one. `capabilities` keeps the same guard-first order.
    public func rendered(narrowedTo name: String? = nil,
                         credentials: some Credentials) async throws(Refused) -> String {
        try await answer(narrowedTo: name, credentials: credentials).text
    }

    /// The same listing as the ONE VALUE both views come off.
    public func answer(narrowedTo name: String? = nil,
                       credentials: some Credentials) async throws(Refused) -> Answer {
        // Profile filtering BEFORE enumeration (ADR 011 clause 10). A masked
        // name never reaches `configured:` and no masked provider is asked.
        // Same funnel as `Dispatcher`; unrunnable keys are included because a
        // rejected row is still inside the maskable vocabulary.
        let visible: Set<String>?
        let visibleModels: Set<String>?
        do {
            visible = try configuration.visibleCLIBackends()
            visibleModels = try configuration.visibleModels()
        } catch {
            throw .unusableConfiguration("\(error)")
        }
        let cli = Set(configuration.backends.keys.filter { visible?.contains($0) ?? true })
        let rejected = Set(configuration.unrunnableBackends.keys
            .filter { visible?.contains($0) ?? true })
        let providers = configuration.providers.filter { provider, _ in
            guard let visibleModels else { return true }
            return visibleModels.contains { ModelBackend($0)?.provider == provider }
        }
        let configured = (Array(cli) + Array(rejected) + Array(providers.keys)).sorted()
        if let name {
            if cli.contains(name) || rejected.contains(name) || providers[name] != nil {
                // Visible — list it.
            } else if configuration.backends[name] != nil
                || configuration.unrunnableBackends[name] != nil
                || configuration.providers[name] != nil {
                throw .maskedBackend(named: name, visible: configured)
            } else {
                throw .unknownBackend(named: name, configured: configured)
            }
        }
        var rows: [Row] = []
        // One order, decided before any question is asked, so which sources
        // cowork chose to contact never depends on who answered first.
        //
        // A row this build cannot run has no program to ask, so it says what it
        // always said. `not_queried` keeps its exact meaning here: cowork did
        // not ask, and never that the program has nothing to offer.
        var askable: [(backend: String, descriptor: Descriptor)] = []
        for backend in (Array(cli) + Array(rejected)).sorted() where name == nil || name == backend {
            guard let descriptor = configuration.backends[backend], descriptor.models != nil else {
                rows.append(Row(backend: backend, listing: .notQueried))
                continue
            }
            askable.append((backend, descriptor))
        }
        rows += await asked(askable, credentials)
        for backend in providers.keys.sorted() where name == nil || name == backend {
            rows.append(await listed(backend, providers[backend]!, credentials))
        }
        rows.sort { $0.backend < $1.backend }
        return bounded(rows)
    }

    /// Every askable program's listing, several at a time.
    ///
    /// **Bounded concurrency, and both halves of the bound matter.** One at a
    /// time makes the answer the SUM of four cold starts, which is the whole
    /// reason a caller stops using the tool; all at once is cowork deciding to
    /// start every agent CLI on somebody's laptop at the same moment for a
    /// question nobody is in a hurry about. `ModelsBound.concurrentSources` is
    /// the middle, and the rows are sorted by the caller afterwards, so which
    /// answer arrived first changes nothing about what is rendered.
    private func asked(_ askable: [(backend: String, descriptor: Descriptor)],
                       _ credentials: some Credentials) async -> [Row] {
        guard !askable.isEmpty else { return [] }
        // Each credential is resolved on THIS side of the task group, in the
        // caller's own order, so a resolution never depends on which program
        // answered first — and a row whose credential cannot be resolved never
        // starts a process at all.
        var admitted: [(backend: String, descriptor: Descriptor,
                        environment: [String: String])] = []
        var refused: [Row] = []
        for (backend, descriptor) in askable {
            switch descriptor.admittingCredential(from: credentials) {
            case let .declaring(environment):
                admitted.append((backend, descriptor, environment))
            case let .halfDeclared(key), let .protectedDestination(key):
                refused.append(Row(backend: backend, listing: .unavailable,
                                   fault: .credentialUnusable, detail: key))
            case let .missing(reference):
                refused.append(Row(backend: backend, listing: .unavailable,
                                   fault: .credentialMissing, detail: Self.spelled(reference)))
            case let .faulted(reference, _):
                // The reference and never the fault's own prose: a source fault
                // carries a path and a line number, and neither belongs in an
                // answer a caller may paste anywhere.
                refused.append(Row(backend: backend, listing: .unavailable,
                                   fault: .credentialUnusable, detail: Self.spelled(reference)))
            }
        }

        let bytes = programBytes
        let wait = programWait
        var answered: [Row] = refused
        await withTaskGroup(of: Row.self) { group in
            var next = 0
            func start() {
                guard next < admitted.count else { return }
                let (backend, descriptor, environment) = admitted[next]
                next += 1
                // Read back off the DESTINATION key, which is exactly where
                // this row's secret was just placed and the same rule
                // `Descriptor.resolvedCredential` keeps. Everything else in
                // this environment came out of the configuration file, and a
                // config file is not a place a secret may be (ADR 006 clause
                // 1) — which is what makes this narrow rather than a scanner.
                let redaction = CredentialRedaction.resolved(
                    descriptor.credentialEnvironmentKey.flatMap { environment[$0] })
                group.addTask {
                    Self.read(backend: backend, await ProgramModels.asked(
                        descriptor.models!, running: descriptor.executable,
                        identity: descriptor.executableIdentity, declaring: environment,
                        redacting: redaction, bytes: bytes, within: wait))
                }
            }
            for _ in 0..<min(ModelsBound.concurrentSources, admitted.count) { start() }
            for await row in group {
                answered.append(row)
                start()
            }
        }
        return answered
    }

    /// One program's answer as a row, with cowork's own rendering rule applied
    /// to every identifier in it.
    ///
    /// The rule is the one an endpoint's identifiers already keep, and it now
    /// covers efforts too — an effort is a value a caller feeds back into
    /// `dispatch`, so an effort cowork cannot render exactly is exactly as
    /// dangerous as an identifier it cannot.
    private static func read(backend: String, _ answer: ProgramModels.Answer) -> Row {
        switch answer {
        case let .fault(fault, detail):
            return Row(backend: backend, listing: .unavailable, fault: fault, detail: detail)
        case let .transcript(lines):
            // NOT put through `renderable`. A transcript announces itself as
            // the program's own words under a key of its own, so a hostile
            // scalar is shown as a visible escape rather than failing the whole
            // row — the `task-display` distinction `HostileScalars` already
            // draws. Refusing here would lose twenty-eight good lines over one.
            return Row(backend: backend, listing: .transcribed, lines: lines)
        case let .catalogue(models, defaultModel):
            let renderable = models.allSatisfy { model in
                Self.renderable(model.id)
                    && model.efforts.allSatisfy(Self.renderable)
                    && (model.defaultEffort.map(Self.renderable) ?? true)
            } && (defaultModel.map(Self.renderable) ?? true)
            guard renderable else {
                return Row(backend: backend, listing: .unavailable,
                           fault: .identifierNotRenderable)
            }
            return Row(backend: backend, listing: .catalogue,
                       models: models, defaultModel: defaultModel)
        }
    }

    /// One provider row, asked and judged.
    private func listed(_ backend: String, _ provider: Provider,
                        _ credentials: some Credentials) async -> Row {
        func failed(_ fault: Fault, _ detail: String? = nil) -> Row {
            Row(backend: backend, listing: .unavailable, fault: fault, detail: detail)
        }
        guard provider.modelsPath != nil else { return failed(.noModelsPath) }
        let credential: String?
        do {
            credential = try provider.resolvedCredential(from: credentials)
        } catch {
            // A plain `catch` rather than `catch let error as Provider.Unusable`.
            // The typed spelling crashes SILGenCleanup on this toolchain — the
            // whole target stops building and the failure reads as thirty-six
            // unrelated test failures.
            switch error {
            case let .credentialMissing(reference):
                return failed(.credentialMissing, Self.spelled(reference))
            case let .credentialUnusable(reference, _):
                return failed(.credentialUnusable, Self.spelled(reference))
            }
        }

        let received = await ask(provider, credential)

        // OVERSIZE FIRST, and the order is the decision. Crossing the ingress
        // bound makes cowork cancel its own receive, and that cancellation
        // arrives as a transport fault of -999. Reading the fault first would
        // report cowork's own limit as something the provider did — the exact
        // misattribution the chat judge already checks in this order to avoid,
        // and this had it backwards.
        if received.oversize { return failed(.responseTooLarge) }
        if let code = received.faultCode { return failed(Self.transport(code)) }
        guard let status = received.status else { return failed(.transportFault) }
        guard status == 200 else { return failed(.httpStatus, String(status)) }

        switch ModelsBody.read(received.body) {
        case .malformed: return failed(.malformedBody)
        case .incomplete: return failed(.incompleteListing)
        case let .listing(ids):
            guard ids.allSatisfy(Self.renderable) else {
                return failed(.identifierNotRenderable)
            }
            // An identifier and nothing beside it. A models listing says
            // nothing about how hard a model may be asked to think, and a
            // default effort invented for an endpoint would be a claim the
            // endpoint never made.
            return Row(backend: backend, listing: .catalogue,
                       models: ids.map { ListedModel(id: $0) })
        }
    }

    /// A reference as configuration spells it — `env:NVIDIA_API_KEY`. The name
    /// and never the value: "you never set this" is useless without saying
    /// which one, and a resolved secret may not enter a diagnostic.
    static func spelled(_ reference: CredentialReference) -> String {
        "\(reference.form.rawValue):\(reference.name)"
    }

    /// Foundation's transport numbers, each kept as itself. A host that does not
    /// resolve, a host that refuses and a connection lost mid-body are three
    /// different fixes, and collapsing them would throw away what cowork had.
    static func transport(_ code: Int) -> Fault {
        switch code {
        case NSURLErrorTimedOut: .timeout
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: .hostNotFound
        case NSURLErrorCannotConnectToHost: .connectionRefused
        case NSURLErrorNetworkConnectionLost: .connectionLost
        default: .transportFault
        }
    }

    /// Whether an identifier may be rendered exactly, which is the only way it
    /// is rendered at all.
    ///
    /// The grammar is one `key: value` per line and an id is remote text, so
    /// `{"id":"safe\nbackend-id: forged"}` — short, well-formed, entirely legal
    /// JSON — would manufacture a field. Escaping it is not the answer: a
    /// caller feeds this value straight back into `dispatch`, and an escaped or
    /// truncated id names nothing. So exactness is bought with a refusal.
    ///
    /// U+0020 is allowed and the rest of `Zs` is not: a real configured model on
    /// this machine has ordinary spaces in its name, and nothing measured needs
    /// NO-BREAK SPACE — which is harder to see and to copy back faithfully.
    static func renderable(_ id: String) -> Bool {
        guard !id.isEmpty else { return false }
        return id.unicodeScalars.allSatisfy { scalar in
            if scalar == " " { return true }
            switch scalar.properties.generalCategory {
            case .control, .format, .surrogate, .privateUse, .unassigned,
                 .lineSeparator, .paragraphSeparator, .spaceSeparator:
                return false
            default:
                return true
            }
        }
    }

    /// The rows as one answer, inside the byte bound.
    ///
    /// A row is rendered whole or its models are dropped whole — never cut. Once
    /// one row's models do not fit, every later row loses its models too, so the
    /// answer does not depend on which rows happened to be small.
    private func bounded(_ rows: [Row]) -> Answer {
        var rendered: [Answer] = []
        var spent = 0
        for row in rows {
            // Two blank-line separators' worth of room is reserved for the rows
            // still to come, so the last row cannot spend the budget the others
            // need to say anything at all.
            let piece = row.rendering(atMost: max(0, Self.answerBytes - spent - 2))
            rendered.append(piece.answer)
            spent += piece.spent + 2
        }
        return Answer([.list("backends", rendered)])
    }

    /// Why a call was refused outright, rather than answered with rows.
    public enum Refused: Error, Equatable, Sendable {
        case unknownBackend(named: String, configured: [String])
        /// Configured globally, hidden from this project by its profile
        /// selection. Named separately from `unknownBackend` because they have
        /// different fixes: one is a typo, the other is a decision somebody
        /// made about this project.
        case maskedBackend(named: String, visible: [String])
        /// The project's profile selection cannot be resolved, so nothing was
        /// listed — serving the whole snapshot would quietly widen reach.
        case unusableConfiguration(String)

        public var text: String {
            switch self {
            case let .unknownBackend(named, configured):
                "no such backend: \(named). Configured backends: "
                    + configured.joined(separator: ", ")
                    + " — unknownBackend refused this call"
            case let .maskedBackend(named, visible):
                "maskedBackend: \(named) is configured but not visible to this project. "
                    + "Visible: \(visible.joined(separator: ", "))"
            case let .unusableConfiguration(detail):
                "unusableConfiguration: \(detail)"
            }
        }
    }
}

// MARK: -

/// An OpenAI-compatible models listing, read strictly.
///
/// Strictly, because "a 2xx arrived" is not the same claim as "this is the
/// catalogue". A member with no usable `id` fails the WHOLE listing rather than
/// being skipped: a list with a hole in it, rendered as a catalogue, is exactly
/// the lie this tool exists not to tell.
enum ModelsBody {
    case listing([String])
    case incomplete
    case malformed

    static func read(_ data: Data) -> ModelsBody {
        // Duplicate keys first, and before the object exists. Foundation keeps
        // the LAST of a repeated key, so `{"has_more":true,"has_more":false}`
        // would otherwise read as complete while the body itself says it is not.
        if duplicated(in: data) { return .malformed }
        guard let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let members = top["data"] as? [Any]
        else { return .malformed }
        switch top["has_more"] {
        case .none: break
        case let flag as Bool: if flag { return .incomplete }
        // Present and not a boolean. Not "therefore false": a body cowork
        // cannot read the pagination of is a body it cannot call complete.
        default: return .malformed
        }
        var ids: [String] = []
        for member in members {
            guard let member = member as? [String: Any],
                  let id = member["id"] as? String, !id.isEmpty
            else { return .malformed }
            ids.append(id)
        }
        return .listing(ids)
    }

    /// Whether any key that decides the reading appears twice at its own level.
    ///
    /// A scan of the decoded key TEXT rather than of raw bytes, so
    /// `"has_more"` and `"has_more"` are recognised as the same key — a
    /// raw-token scanner would pass the obvious test and miss exactly that.
    ///
    /// Internal rather than private because `ProgramModels` runs the same scan
    /// over a JSON-RPC reply, where `nextCursor` is the member with `has_more`'s
    /// hazard exactly. One scanner, so two readers cannot come to disagree
    /// about what a repeated key means.
    static func duplicated(in data: Data) -> Bool {
        var scanner = JSONKeyScan(data)
        return scanner.hasDuplicate()
    }
}

/// A minimal JSON scan that answers one question: does any object repeat a key?
///
/// Only the structure is walked; values are skipped. It decodes escapes in key
/// names before comparing, which is the whole point of not doing this with a
/// regular expression over the bytes.
private struct JSONKeyScan {
    private let bytes: [UInt8]
    private var index = 0

    init(_ data: Data) { bytes = Array(data) }

    mutating func hasDuplicate() -> Bool {
        skipSpace()
        return value()
    }

    /// How deep this scan will follow a body before giving up.
    ///
    /// A hostile listing of forty thousand nested `[` is a few kilobytes on the
    /// wire — nowhere near the ingress bound — and would recurse this scan
    /// straight through the stack. The bound is generous for any real listing
    /// and answers "no duplicate found" past it, which is safe: giving up on
    /// the scan never turns a malformed body into a catalogue, because the
    /// decode that follows still has to succeed.
    private static let deepest = 64

    private mutating func value(_ depth: Int = 0) -> Bool {
        guard depth < Self.deepest else { return false }
        skipSpace()
        guard index < bytes.count else { return false }
        switch bytes[index] {
        case UInt8(ascii: "{"): return object(depth)
        case UInt8(ascii: "["): return array(depth)
        case UInt8(ascii: "\""): _ = string(); return false
        default: skipPrimitive(); return false
        }
    }

    private mutating func object(_ depth: Int) -> Bool {
        index += 1
        var seen: Set<String> = []
        while index < bytes.count {
            skipSpace()
            if index < bytes.count, bytes[index] == UInt8(ascii: "}") { index += 1; return false }
            guard index < bytes.count, bytes[index] == UInt8(ascii: "\"") else { return false }
            guard let key = string() else { return false }
            if !seen.insert(key).inserted { return true }
            skipSpace()
            guard index < bytes.count, bytes[index] == UInt8(ascii: ":") else { return false }
            index += 1
            let before = index
            if value(depth + 1) { return true }
            skipSpace()
            if index < bytes.count, bytes[index] == UInt8(ascii: ",") { index += 1 }
            // A pass that consumed nothing would repeat forever. It means the
            // body is malformed, which the decode after this will establish —
            // this scan's only job is to stop.
            guard index > before else { return false }
        }
        return false
    }

    private mutating func array(_ depth: Int) -> Bool {
        index += 1
        while index < bytes.count {
            skipSpace()
            if index < bytes.count, bytes[index] == UInt8(ascii: "]") { index += 1; return false }
            let before = index
            if value(depth + 1) { return true }
            skipSpace()
            if index < bytes.count, bytes[index] == UInt8(ascii: ",") { index += 1 }
            // `{"data":[}` reaches here having consumed nothing: `}` is not a
            // closing bracket, and skipping a primitive stops on it without
            // advancing. Without this the loop never ends and the whole server
            // wedges on one hostile body — the worst thing in the review.
            guard index > before else { return false }
        }
        return false
    }

    /// One JSON string, with its escapes decoded, so two spellings of one key
    /// compare equal.
    private mutating func string() -> String? {
        index += 1
        var scalars = ""
        while index < bytes.count {
            let byte = bytes[index]
            if byte == UInt8(ascii: "\"") { index += 1; return scalars }
            if byte == UInt8(ascii: "\\") {
                index += 1
                guard index < bytes.count else { return nil }
                let escape = bytes[index]
                index += 1
                switch escape {
                case UInt8(ascii: "u"):
                    guard index + 4 <= bytes.count,
                          let code = UInt32(String(decoding: bytes[index..<index + 4],
                                                   as: UTF8.self), radix: 16)
                    else { return nil }
                    index += 4
                    var scalar = code
                    // A SURROGATE PAIR IS ONE CHARACTER, and joining it is what
                    // makes two spellings of a key compare equal. Left as two
                    // halves, `"𝄞"` and the literal `"𝄞"` are two
                    // different keys to this scan and one key to the decoder —
                    // which is a duplicate slipping past the whole point of it.
                    if (0xD800...0xDBFF).contains(code),
                       index + 6 <= bytes.count,
                       bytes[index] == UInt8(ascii: "\\"),
                       bytes[index + 1] == UInt8(ascii: "u"),
                       let low = UInt32(String(decoding: bytes[index + 2..<index + 6],
                                               as: UTF8.self), radix: 16),
                       (0xDC00...0xDFFF).contains(low) {
                        scalar = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
                        index += 6
                    }
                    // A half that never found its partner cannot become a
                    // scalar; a marker stands in so two of them still compare
                    // as one key would.
                    scalars.append(Unicode.Scalar(scalar).map(Character.init) ?? "\u{FFFD}")
                case UInt8(ascii: "n"): scalars.append("\n")
                case UInt8(ascii: "t"): scalars.append("\t")
                case UInt8(ascii: "r"): scalars.append("\r")
                case UInt8(ascii: "b"): scalars.append("\u{08}")
                case UInt8(ascii: "f"): scalars.append("\u{0C}")
                default: scalars.append(Character(Unicode.Scalar(escape)))
                }
                continue
            }
            // A multi-byte scalar arrives one byte at a time; collected as bytes
            // and decoded at the end would be another pass, so it is decoded
            // here through the same append.
            let start = index
            var length = 1
            if byte >= 0xF0 { length = 4 } else if byte >= 0xE0 { length = 3 }
                else if byte >= 0xC0 { length = 2 }
            index = min(bytes.count, start + length)
            scalars += String(decoding: bytes[start..<index], as: UTF8.self)
        }
        return nil
    }

    private mutating func skipPrimitive() {
        while index < bytes.count {
            let byte = bytes[index]
            if byte == UInt8(ascii: ",") || byte == UInt8(ascii: "}")
                || byte == UInt8(ascii: "]") { return }
            index += 1
        }
    }

    private mutating func skipSpace() {
        while index < bytes.count, bytes[index] == UInt8(ascii: " ")
            || bytes[index] == UInt8(ascii: "\n") || bytes[index] == UInt8(ascii: "\t")
            || bytes[index] == UInt8(ascii: "\r") {
            index += 1
        }
    }
}
