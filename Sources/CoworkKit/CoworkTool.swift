/// THE NAME OF EVERY TOOL COWORK SERVES, in the one place both layers read.
///
/// ```
///   dispatch_*   the work: start it, steer it, watch it, read it back
///   backend_*    what can do the work: which rows, which models, which prove out
/// ```
///
/// **The families are the discovery mechanism**, and they were bought with a
/// measured failure. The thirteen tools used to be thirteen bare words —
/// `dispatch`, `status`, `hands`, `catalogue` — and on 2026-09-02 an agent that
/// needed to name a model read `capabilities`, read `catalogue`, guessed a
/// `model` argument, was refused, and asked a human. Three tools were in front
/// of it and no name told it which one answered its question. A prefix that
/// groups and a verb that says what happens are what a caller scanning a list
/// has instead of thirteen unrelated words.
///
/// **In CoworkKit rather than in the transport, because CoworkKit NAMES CALLS.**
/// `DispatchStatus.nextCall` mints the `next:` directive a live dispatch carries
/// — `{"tool":"dispatch_wait",…}` — and the monitor's terminal block mints
/// another. A tool renamed in `main.swift` alone would leave both of those
/// directing callers to tools that do not exist, which is the worst version of
/// this defect: not a tool you cannot find, but a tool cowork itself told you to
/// call.
///
/// No core tool begins with `role_` or `project_role_`, so a role template can
/// still shadow none of these (ADR 013 clause 2) — and now no role tool can be
/// mistaken for a core one either, because every core tool carries its family.
public enum CoworkTool: String, CaseIterable, Sendable {
    // The work, from the caller's side.
    case start = "dispatch_start"
    case resume = "dispatch_resume"
    case reply = "dispatch_reply"
    case finish = "dispatch_finish"
    case cancel = "dispatch_cancel"
    case status = "dispatch_status"
    case wait = "dispatch_wait"
    case output = "dispatch_output"
    case list = "dispatch_list"
    case tags = "dispatch_tags"
    // What can do the work.
    case backends = "backend_list"
    case models = "backend_models"
    case prove = "backend_prove"

    /// The served name, as a caller types it.
    public var name: String { rawValue }
}

public extension CoworkTool {
    /// Every name this build serves.
    static var served: Set<String> { Set(allCases.map(\.rawValue)) }

    /// The pre-2026-09-03 spelling of each tool, and what replaced it.
    ///
    /// **REFUSED, not aliased**, and that is ADR 031 clause 4 applied to twelve
    /// more names: a surface answering both spellings teaches callers that
    /// either is correct and doubles every future contract question. What the
    /// old names buy is one sentence — a caller who types `dispatch` is told
    /// `dispatch_start` by name, once, and never has to guess which of thirteen
    /// new words replaced the one it knew.
    ///
    /// `follow_up` and `send` are here too. They were removed by ADR 031 clause
    /// 4 with no forwarding at all, and a caller that typed one got
    /// `no such tool` — true, and no help. They resolve now for the same reason
    /// the twelve do.
    static let renamed: [String: CoworkTool] = [
        "dispatch": .start,
        "resume": .resume,
        "follow_up": .resume,
        "reply": .reply,
        "send": .reply,
        "finish": .finish,
        "cancel": .cancel,
        "status": .status,
        "wait": .wait,
        "output": .output,
        "list": .list,
        "tags": .tags,
        "capabilities": .backends,
        "catalogue": .models,
        "hands": .prove,
    ]

    /// What a caller who typed a retired spelling is told, or `nil` for a name
    /// that never named a tool here.
    ///
    /// It names the replacement EXACTLY, because the caller is a language model
    /// reading one line and a near-miss is another round trip. It also says the
    /// old name is gone rather than deprecated: a message that reads like a
    /// warning is one a caller retries.
    static func renaming(_ name: String) -> String? {
        guard let now = renamed[name] else { return nil }
        return "`\(name)` is not a tool cowork serves. It was renamed to "
            + "`\(now.rawValue)`: every tool is now `dispatch_*` for one piece of "
            + "work or `backend_*` for what can do the work. Call "
            + "`\(now.rawValue)` with the same arguments — the old spelling is "
            + "removed rather than aliased, so it will not start working again."
    }
}
