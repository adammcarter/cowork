/// One member of a profile: the thing it lets a project reach.
///
/// ADR 012 clause 2 fixes these three and no others — an exact CLI backend, a
/// whole endpoint provider (meaning every model currently discovered from it),
/// or one exact model. There is no wildcard and no pattern, because a member
/// that matches by shape would let a backend added later join a profile nobody
/// revisited.
public enum BackendSelector: Hashable, Sendable {
    case cli(String)
    case provider(String)
    case model(provider: String, model: String)
}

/// Something a project can actually name in a dispatch.
///
/// A provider is not one of these: a provider is a place models come from, and
/// work is given to a model.
public enum BackendIdentity: Hashable, Sendable {
    case cli(String)
    case model(provider: String, model: String)
}

/// A backend the project may reach, and whether it is there right now.
///
/// The two travel together because ADR 012 clause 8 keeps them apart in
/// meaning: configuration decides what may be reached, and the live world
/// decides what answers. Collapsing them would report a model the server has
/// not loaded as one nobody configured.
public struct VisibleBackend: Hashable, Sendable {
    public enum Availability: Hashable, Sendable {
        case available
        /// Statically valid — its provider is declared — but not currently
        /// discovered. Reported rather than dropped.
        case notCurrentlyDiscovered
    }

    public let identity: BackendIdentity
    public let availability: Availability

    public init(_ identity: BackendIdentity, availability: Availability = .available) {
        self.identity = identity
        self.availability = availability
    }
}

/// A named allow-list, defined only in trusted global configuration (clause 1).
///
/// Members are a list rather than a set because that is how configuration
/// writes them — and because clause 5's "order carries no routing meaning" is
/// only a claim worth testing while an order exists to be ignored.
public struct Profile: Equatable, Sendable {
    public let name: String
    public let members: [BackendSelector]

    public init(name: String, members: [BackendSelector]) {
        self.name = name
        self.members = members
    }
}

/// What a project asked for.
///
/// Absent and empty are deliberately not the same value (clause 4, and ADR 005
/// clause 9): no `profiles` key means "everything the user authorised", and
/// `profiles = []` means "nothing". Collapsing them into a default is how a
/// project asking for nothing ends up with everything.
public enum ProfileSelection: Equatable, Sendable {
    case absent
    case selecting([String])
}

/// What the global backends, the declared profiles, and a project's selection
/// come to between them.
public enum ProfileResolution {

    /// A configuration mistake. Every case here is static: it is wrong in the
    /// file and stays wrong, unlike a provider being unreachable, which is a
    /// fact about right now (ADR 005 clause 4).
    public enum Invalid: Error, Equatable, Sendable {
        case duplicateProfileDeclared(String)
        case duplicateProfileSelected(String)
        case unknownProfileSelected(String)
        case unknownCLIBackend(profile: String, named: String)
        case undeclaredProvider(profile: String, named: String)
    }

    /// The deduplicated union of the selected profiles' members (clause 3).
    public static func visibleBackends(
        selecting selection: ProfileSelection,
        from profiles: [Profile],
        of catalogue: BackendCatalogue
    ) throws(Invalid) -> Set<VisibleBackend> {
        // Every DECLARED profile is checked, not only the selected ones. A typo
        // in a profile nobody has selected yet is still a typo, and finding it
        // when some future project happens to name that profile makes it that
        // project's mysterious problem rather than this file's obvious one.
        var declared = Set<String>()
        for profile in profiles {
            // Two declarations of one name is an ambiguity, not a merge and not
            // a last-one-wins. Resolving it silently — as picking the first
            // match would — means the profile a project selects is decided by
            // where it happens to sit in the file (ADR 005 clause 2).
            guard declared.insert(profile.name).inserted else {
                throw .duplicateProfileDeclared(profile.name)
            }
            try validate(profile, against: catalogue)
        }

        guard case let .selecting(names) = selection else {
            return everything(in: catalogue)
        }

        var seen = Set<String>()
        var visible = Set<VisibleBackend>()
        for name in names {
            // Names are a set (clause 3). Accepting a duplicate would invite the
            // reading that naming something twice gives it weight, and a profile
            // is an allow-list, never a ranking.
            guard seen.insert(name).inserted else {
                throw .duplicateProfileSelected(name)
            }
            guard let profile = profiles.first(where: { $0.name == name }) else {
                throw .unknownProfileSelected(name)
            }
            for member in profile.members {
                visible.formUnion(expand(member, in: catalogue))
            }
        }
        return visible
    }

    /// Everything the user globally authorised — the meaning of an absent
    /// selection, and the ceiling every selection stays under.
    private static func everything(in catalogue: BackendCatalogue) -> Set<VisibleBackend> {
        var visible = Set(catalogue.cli.map { VisibleBackend(.cli($0)) })
        for provider in catalogue.providers {
            visible.formUnion(expand(.provider(provider), in: catalogue))
        }
        return visible
    }

    private static func expand(
        _ member: BackendSelector,
        in catalogue: BackendCatalogue
    ) -> Set<VisibleBackend> {
        switch member {
        case let .cli(name):
            [VisibleBackend(.cli(name))]
        case let .provider(name):
            // Dynamic on purpose: a model added to this provider joins the
            // profile without anybody editing it. A provider with nothing
            // discovered contributes nothing — it names no model itself, so
            // there is nothing being dropped.
            Set((catalogue.discovered[name] ?? []).map {
                VisibleBackend(.model(provider: name, model: $0))
            })
        case let .model(provider, model):
            [VisibleBackend(.model(provider: provider, model: model),
                            availability: catalogue.discovered[provider]?.contains(model) == true
                                ? .available
                                : .notCurrentlyDiscovered)]
        }
    }

    private static func validate(
        _ profile: Profile,
        against catalogue: BackendCatalogue
    ) throws(Invalid) {
        for member in profile.members {
            switch member {
            case let .cli(name):
                guard catalogue.cli.contains(name) else {
                    throw .unknownCLIBackend(profile: profile.name, named: name)
                }
            case let .provider(name):
                guard catalogue.providers.contains(name) else {
                    throw .undeclaredProvider(profile: profile.name, named: name)
                }
            case let .model(provider, _):
                // The provider must be declared; the model need not be loaded.
                guard catalogue.providers.contains(provider) else {
                    throw .undeclaredProvider(profile: profile.name, named: provider)
                }
            }
        }
    }
}

/// What is globally configured, and what the endpoints are serving right now.
///
/// Static declarations and live facts sit in one value but stay distinguishable
/// (ADR 005 clause 4): `providers` is what the file declares, `discovered` is
/// what answered.
public struct BackendCatalogue: Equatable, Sendable {
    public let cli: Set<String>
    public let providers: Set<String>
    public let discovered: [String: Set<String>]

    public init(cli: Set<String>, providers: Set<String>, discovered: [String: Set<String>] = [:]) {
        self.cli = cli
        self.providers = providers
        self.discovered = discovered
    }
}
