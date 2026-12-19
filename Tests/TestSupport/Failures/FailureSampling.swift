import CoworkFailures

/// One failure type's cases, walked with the compiler's help.
///
/// `Kind` is a payload-free twin of the type's cases. `kind(of:)` and
/// `sample(_:detail:)` are switches with no default, so a case added in
/// production stops this file building until it has a twin and a sample.
public protocol FailureSampling {
  associatedtype Failure: FailureNaming
  associatedtype Kind: CaseIterable, RawRepresentable where Kind.RawValue == String

  /// Which case a value is.
  static func kind(of failure: Failure) -> Kind
  /// A real value of the case, whose text payloads carry `detail`.
  static func sample(
    _ kind: Kind,
    detail: String,
  ) -> Failure
}

public extension FailureSampling {
  /// The type as the catalogue lists it.
  static var catalogued: CataloguedFailure {
    CataloguedFailure(typeName: typeName) { detail in
      Kind.allCases.map { kind in
        let failure = sample(kind, detail: detail)
        return FailureSample(
          caseName: kind.rawValue,
          failure: failure,
          readBack: Self.kind(of: failure).rawValue,
        )
      }
    }
  }

  /// The type's name without its module: `SystemProcessDiscovery.ScanFailed`
  /// for a nested one.
  static var typeName: String {
    String(reflecting: Failure.self).split(separator: ".").dropFirst().joined(separator: ".")
  }
}
