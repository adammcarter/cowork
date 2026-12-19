import CoworkFailures

/// Every case of FailureAbout, built with a detail: a wordless error said about
/// a dispatch id written out, so failure words need nothing above themselves.
public enum FailureAboutSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case about
  }

  public static func kind(of failure: FailureAbout) -> Kind {
    _ = failure
    return .about
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> FailureAbout {
    switch kind {
    case .about: FailureAbout(
        UnwordedFailureSamples.sample(.whole, detail: detail),
        subject: "d_00000000000000000000000007",
      )
    }
  }
}
