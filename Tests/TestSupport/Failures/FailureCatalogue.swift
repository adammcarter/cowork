/// Every failure type in Sources, each with a sample of every case.
public enum FailureCatalogue {
  public static let all: [CataloguedFailure] = [
    UnwordedFailureSamples.catalogued,
    FailureAboutSamples.catalogued,
    FileAccessFailureSamples.catalogued,
    CredentialSourceFaultSamples.catalogued,
    RouteFailureSamples.catalogued,
    MalformedSamples.catalogued,
    SocketRefusalSamples.catalogued,
    FramingRefusalSamples.catalogued,
    WireFaultSamples.catalogued,
  ]
}
