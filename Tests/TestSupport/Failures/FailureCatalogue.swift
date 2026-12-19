/// Every failure type in Sources, each with a sample of every case.
public enum FailureCatalogue {
  public static let all: [CataloguedFailure] = [
    UnwordedFailureSamples.catalogued,
    FailureAboutSamples.catalogued,
    FileAccessFailureSamples.catalogued,
    CredentialSourceFaultSamples.catalogued,
    RouteFailureSamples.catalogued,
    MalformedSamples.catalogued,
    RecordStoreFailureSamples.catalogued,
    ConversationFailureSamples.catalogued,
    OutputStoreFailureSamples.catalogued,
    OutputCeilingFailureSamples.catalogued,
    SocketRefusalSamples.catalogued,
    FramingRefusalSamples.catalogued,
    LockRefusalSamples.catalogued,
    WireFaultSamples.catalogued,
    SpawnFailureSamples.catalogued,
    InputFailureSamples.catalogued,
    ToolServerRefusalSamples.catalogued,
    EnvironmentRefusalSamples.catalogued,
    InvocationRefusalSamples.catalogued,
  ]
}
