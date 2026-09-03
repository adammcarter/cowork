import CoworkKit

/// EVERY SESSION ATTACHED TO ONE COWORK, and the one rule that governs when it
/// may leave.
///
/// **A daemon never exits while a dispatch is live.** That is the whole of the
/// upgrade design and the only invariant here worth the name: a new build waits
/// — for an hour, if a worker runs for an hour — rather than a running worker
/// dying because somebody installed something. The alternative was swapping code
/// under live work, and this is the cost of not doing that.
public actor Attachments {
    private var registries: [ObjectIdentifier: Registry] = [:]
    public private(set) var retiring: String?

    public init() {}

    public func attach(_ registry: Registry) {
        registries[ObjectIdentifier(registry)] = registry
    }

    public func detach(_ registry: Registry) {
        registries.removeValue(forKey: ObjectIdentifier(registry))
    }

    /// Stop taking sessions. Everything already attached keeps its worker, its
    /// conversation and its transcript.
    public func retire(because reason: String) {
        if retiring == nil { retiring = reason }
    }

    /// Every dispatch every attached session is still holding — exactly the set
    /// `Registry.shutdown` would end, which is what makes "no dispatch is live"
    /// the same claim as "nothing dies if this process exits now".
    public func liveDispatches() async -> Int {
        var total = 0
        for registry in registries.values { total += await registry.liveCount }
        return total
    }

    /// May this daemon leave? Only while retiring, and only with nothing live.
    public func mayLeave() async -> Bool {
        guard retiring != nil else { return false }
        return await liveDispatches() == 0
    }
}

