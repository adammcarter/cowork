import CoworkKit

/// EVERY SESSION'S LIVE DISPATCHES, HELD BY THE DAEMON AND NOT BY A CONNECTION.
///
/// **The defect this exists to end, measured 2026-09-03 at 23:21.** A session
/// typed `/mcp reconnect cowork` with three attached workers running. All three
/// records read `cancellation-cause: shutdown` and the worker processes were
/// gone within seconds; three lanes lost forty-five minutes of uncommitted work.
/// The daemon was calling `Registry.shutdown()` when a connection hung up —
/// which was the right rule for exactly as long as a cowork server WAS a
/// session, because the process died with its client and its workers had to go
/// with it. Under a daemon the process is still there, still holding the pipes,
/// and a reconnect is a hangup followed by a new connection from the same place.
///
/// So a registry's life is a SESSION'S rather than a CONNECTION'S:
///
/// ```
///   first connection    a registry is made for this session and attached to
///                       the drain
///   hangup              the connection lets go. the registry, its guardians,
///                       its waiters and its live slots all stay
///   reconnect           the same session finds the SAME registry, so its
///                       dispatches are listable, waitable and cancellable
///   drained + nobody    the registry is dropped and detached
///   the daemon leaves   every registry is shut down, which is the one
///                       departure that really does take the workers
/// ```
///
/// **The same registry rather than a transfer of guardians, and that is the
/// whole design decision.** `Registry` holds its waiters in-actor, keyed by
/// dispatch, and wakes them from the settlement that runs inside itself. Moving
/// a live guardian into some other registry would leave a reconnected session
/// able to SEE its worker and unable to wait on it — the settlement would wake
/// waiters in the registry the guardian left. Keeping the object is what makes
/// `dispatch_wait` after a reconnect work at all, and it costs nothing: the
/// station's other collaborators are rebuilt per connection and re-pointed at
/// it through `serveTurnsWith` and `diagnose(with:)`, which were already
/// setters.
///
/// It sits beside `Attachments` rather than inside `Ground` because `Ground` is
/// what one PROCESS holds whoever it is serving, and says in as many words that
/// nothing per-session lives there. A map KEYED by session is not one session
/// reading another's — no session can reach a registry that is not its own, and
/// there is no operation here that takes a key it was not given.
public actor SessionRegistries {
    /// One session's registry, and how many connections are holding it right
    /// now.
    ///
    /// A COUNT rather than a flag, because a session may briefly have two
    /// connections: a client that reconnects can attach before the old
    /// connection's hangup has been noticed, and a flag would let the late
    /// hangup drop a registry the new connection is using.
    private struct Held {
        var registry: Registry
        var connections: Int
    }

    private var held: [String: Held] = [:]

    public init() {}

    /// This session's registry, made on its first connection and found on every
    /// one after that.
    ///
    /// `making` is called only when there is nothing to find, so a reconnecting
    /// session never builds a second registry over its own live work. It is a
    /// closure rather than a value because building one needs this connection's
    /// configuration snapshot, and asking for that up front would cost a
    /// snapshot read on every reconnect for a registry that already exists.
    ///
    /// **The retention bounds are the FIRST connection's**, and that is a known
    /// limit rather than an oversight: `sealedCeiling` and `sealedAge` are
    /// `let` on the registry, so a session that reconnects after editing
    /// `retention` goes on sealing under the snapshot it started with until its
    /// work drains and its registry is dropped. Widening the registry to take a
    /// new bound mid-life would mean a seal budget that changes underneath a
    /// run, which is a larger change than this one and not this one's to make.
    ///
    /// Attached to the drain HERE, on creation, and detached only when the
    /// registry is dropped — never on hangup. A worker orphaned by a hangup
    /// must go on counting toward `liveDispatches`, or a daemon asked to retire
    /// would find nothing live and exit out from under it.
    public func take(_ session: String, attachedTo attachments: Attachments,
                     making: () -> Registry) async -> Registry {
        if var existing = held[session] {
            existing.connections += 1
            held[session] = existing
            return existing.registry
        }
        let registry = making()
        held[session] = Held(registry: registry, connections: 1)
        await attachments.attach(registry)
        return registry
    }

    /// This connection has gone. The session's work has not.
    ///
    /// Nothing is ended here, which is the entire point. The registry is
    /// dropped only if this was the last connection holding it AND it has
    /// nothing live — a session that hung up with a worker still running keeps
    /// its registry, because that is the state this whole change exists to
    /// allow.
    public func release(_ session: String, attachedTo attachments: Attachments) async {
        guard var existing = held[session] else { return }
        existing.connections = max(0, existing.connections - 1)
        held[session] = existing
        await reap(session, attachedTo: attachments)
    }

    /// Drop every session that has drained and has nobody attached.
    ///
    /// Swept rather than noticed, because nothing wakes when the last worker of
    /// a hung-up session finishes: the connection that would have observed it
    /// left an hour ago. The daemon's existing watch is what calls this, on the
    /// same tick it asks whether it may leave.
    ///
    /// A registry with live work and no connection is NOT reaped. It is exactly
    /// the state a hung-up session is in, and dropping it would detach a live
    /// worker from the drain and leave nothing able to stop it.
    public func reapDrained(attachedTo attachments: Attachments) async {
        for session in held.keys { await reap(session, attachedTo: attachments) }
    }

    private func reap(_ session: String, attachedTo attachments: Attachments) async {
        guard let existing = held[session], existing.connections == 0 else { return }
        guard await existing.registry.liveCount == 0 else { return }
        held.removeValue(forKey: session)
        await attachments.detach(existing.registry)
    }

    /// The daemon is leaving, so everything it holds goes with it.
    ///
    /// This is the departure that really does end a session's workers, and
    /// after this change it is the ONLY one. Each registry drains through its
    /// own `shutdown` — the ending is claimed and made durable before any
    /// worker is signalled — so a caller reads cowork's own ending rather than
    /// the failure its signal would otherwise have produced.
    public func shutdownEverything() async {
        let leaving = held.values.map(\.registry)
        held.removeAll()
        await withTaskGroup(of: Void.self) { group in
            for registry in leaving {
                group.addTask { await registry.shutdown() }
            }
        }
    }

    /// How many sessions this daemon is holding a registry for. For the drain
    /// watch and for anything that has to say what the daemon is carrying.
    public var count: Int { held.count }
}
