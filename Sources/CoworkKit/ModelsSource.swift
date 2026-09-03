import Foundation

/// How a configured PROGRAM can be asked what models it offers, as a CLOSED
/// registry of reviewed sources.
///
/// The same shape `SessionDriver` has, for the same reason ADR 007 clause 5
/// gives: **configuration selects an identifier and authors nothing.** A row
/// says WHICH format its program speaks and WHERE — the arguments that make it
/// speak — and code owns HOW to speak it. Nothing here may arrive through a
/// file: no separator, no marker to strip, no field name, no regular
/// expression. Configuration that can author the reading of an answer can
/// author the answer.
///
/// **Named for the wire and never for a vendor.** Two programs speaking one
/// format select one source, and no name in this file is a product's. That is
/// checkable rather than merely intended: nothing under `Sources/` names a CLI
/// agent, and this registry is where the temptation would have landed.
///
/// There is no version and no fingerprint, unlike `SessionDriver`. A driver is
/// FROZEN into a live record and has to prove protocol equality to a process
/// that never had it; a models source is asked live, answered, and forgotten —
/// there is nothing for a version to prove.
public struct ModelsSource: Equatable, Sendable {

    /// The wire itself, as the thing code switches on. Separate from the
    /// identifier so the spelling a file uses and the behaviour cowork runs
    /// cannot drift apart: a new spelling is a new member here or it is
    /// nothing.
    public enum Wire: Equatable, Sendable {
        /// Run the program and read what it PRINTS.
        ///
        /// Cowork does not parse it. What comes back is the program's own
        /// lines, reproduced verbatim and rendered as such — see
        /// `Catalogue.Listing.transcribed` for why that is the honest answer
        /// rather than a weaker one.
        case commandOutput
        /// Open a JSON-RPC conversation on the program's stdin and stdout and
        /// ask it for its models.
        ///
        /// Line-delimited JSON both ways: `initialize`, then `model/list`, each
        /// with an id, and the reply matched by that id. Structured, so this
        /// source yields exact model identifiers AND the efforts each model
        /// accepts — which is the half of the question no printed listing on
        /// this machine answers.
        case stdioJSONRPCModelList
    }

    /// What a row writes in `source = "…"`.
    public let identifier: String
    public let wire: Wire

    private init(identifier: String, wire: Wire) {
        self.identifier = identifier
        self.wire = wire
    }

    /// `command_output`: the program prints its answer, and cowork reproduces
    /// what it printed.
    public static let commandOutput = ModelsSource(identifier: "command_output",
                                                   wire: .commandOutput)

    /// `stdio_jsonrpc_model_list`: JSON-RPC over stdio, method `model/list`.
    ///
    /// The method is part of the SOURCE and not of the row, deliberately. A
    /// configurable method name would let a file point cowork's handshake at
    /// any procedure a program exposes and read whatever came back as a model
    /// listing — configuration authoring a protocol, one key at a time.
    public static let stdioJSONRPCModelList =
        ModelsSource(identifier: "stdio_jsonrpc_model_list", wire: .stdioJSONRPCModelList)

    /// Every source this build has reviewed. A list rather than a predicate, so
    /// a refusal can enumerate what was on offer.
    public static let reviewed: [ModelsSource] = [commandOutput, stdioJSONRPCModelList]

    /// The reviewed source with this identifier, or `nil` — which is a refusal
    /// and never a reason to invent one.
    public static func named(_ identifier: String) -> ModelsSource? {
        reviewed.first { $0.identifier == identifier }
    }
}

/// What a `[cli.<name>.models]` sub-table amounts to: a selected source and the
/// arguments that make the program speak it.
///
/// The EXECUTABLE is not here, and its absence is the point. A models table
/// runs the row's own `executable` and nothing else — a second pathname in this
/// table would be a way to run an arbitrary program under a row an operator
/// reviewed for a different one, which is the whole of what `executable`'s
/// freezing and re-verification exist to prevent.
public struct ModelsSelection: Equatable, Sendable {
    public let source: ModelsSource
    /// The arguments, exactly as declared. No token is substituted into them:
    /// there is no task, no workspace, no model and no handle in a listing, and
    /// a substitution nobody needs is a substitution somebody can aim.
    ///
    /// May be EMPTY, and empty is a decision rather than an omission — a
    /// program whose bare invocation lists its models. The key is still
    /// required, so a row that simply forgot is refused where the line was
    /// written.
    public let arguments: [String]

    public init(source: ModelsSource, arguments: [String]) {
        self.source = source
        self.arguments = arguments
    }
}

/// One model a source structurally identified, with whatever that source said
/// about how it may be run.
///
/// Everything optional here is optional because SOURCES DIFFER, and an absent
/// field means the source said nothing — never that the answer is no. A printed
/// listing names no efforts, and inventing a plausible set for it is exactly
/// the guess that has an agent dispatching `xhigh` at a model whose harness
/// wants `max`.
public struct ListedModel: Equatable, Sendable {
    /// The exact bytes, never escaped and never truncated, because this is the
    /// value a caller feeds back into `dispatch`.
    public let id: String
    /// The efforts this model accepts, in the order the source gave them.
    /// Empty where the source says nothing.
    public let efforts: [String]
    /// What runs when a dispatch names no effort, where the source says.
    public let defaultEffort: String?

    public init(id: String, efforts: [String] = [], defaultEffort: String? = nil) {
        self.id = id
        self.efforts = efforts
        self.defaultEffort = defaultEffort
    }
}

/// What asking ONE program costs, at most.
///
/// Every number here is cowork's own and none is configurable. A row that could
/// name its own ceiling could name one that never expires, and the bound exists
/// precisely so a program cowork does not control cannot hold the tool open.
public enum ModelsBound {

    /// The most of a program's output cowork will read, in bytes.
    ///
    /// 256 KiB. Measured on this machine 2026-09-03, over the four configured
    /// programs: a 7,174-byte JSON-RPC reply, and printed listings of 113,
    /// 1,552 and 10,809 bytes. So this is twenty-four times the largest thing
    /// that has ever come back — generous for any real listing, and small
    /// enough that four of them at once is a megabyte rather than whatever a
    /// program felt like printing.
    ///
    /// Crossing it is a FAULT and never a truncation. A listing cut in the
    /// middle, rendered as an answer, is a caller told a model does not exist.
    public static let outputBytes = 256 * 1024

    /// The most wall time one program gets to answer.
    ///
    /// Twenty seconds. Measured 2026-09-03: THREE of the four configured
    /// programs answered in 0.72s, 0.89s and 1.15s, and the JSON-RPC
    /// conversation end to end in 0.13s. Twenty is roomy enough for a cold
    /// start on a busy machine and short enough that a program which has wedged
    /// does not become the tool's own latency.
    ///
    /// The fourth took 43 seconds and reaches this bound as a `timeout`, which
    /// is the right answer rather than a number to raise: its `models` argument
    /// is not a subcommand at all, so it starts a whole coding session that
    /// reads the word as a prompt. A row like that declares no models table and
    /// says `not_queried` — the example configuration spells out why.
    ///
    /// It bounds COWORK'S WAIT and then ends the program: the group is killed,
    /// so a helper the program started goes with it (ADR 022 clause 4).
    public static let wait: Duration = .seconds(20)

    /// How long a program gets to leave on its own after cowork has finished
    /// with it, before the group is killed.
    ///
    /// A conversational source closes the program's stdin when it has its
    /// answer, which is how such a program is told to go. This bounds cowork's
    /// politeness about that and nothing else.
    public static let closingGrace: Duration = .milliseconds(200)

    /// How many programs cowork will have running at once.
    ///
    /// Four, which is the number of CLI rows a real configuration on this
    /// machine has. Each one is a whole agent CLI starting up, so this is a
    /// cap on a load spike rather than a throughput knob: asking them one at a
    /// time would make an answer the sum of four cold starts, and asking
    /// twenty at once would be cowork deciding to stress somebody's laptop for
    /// a question nobody is in a hurry about.
    public static let concurrentSources = 4

    /// How often a wait re-asks whether the program has ended or answered. The
    /// same cadence `TeardownRunner` uses for the same kind of loop.
    static let pollInterval: Duration = .milliseconds(20)
}
