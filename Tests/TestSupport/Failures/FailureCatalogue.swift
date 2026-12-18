/// Every failure type in Sources, each with a sample of every case.
public enum FailureCatalogue {
  public static let all: [CataloguedFailure] = [
    UnwordedFailureSamples.catalogued,
    FileAccessFailureSamples.catalogued,
    CredentialSourceFaultSamples.catalogued,
    RouteFailureSamples.catalogued,
    MalformedSamples.catalogued,
    RoleFailureSamples.catalogued,
    RecordStoreFailureSamples.catalogued,
    ConversationFailureSamples.catalogued,
    TaskNoteFailureSamples.catalogued,
    OutputStoreFailureSamples.catalogued,
    OutputCeilingFailureSamples.catalogued,
    SocketRefusalSamples.catalogued,
    FramingRefusalSamples.catalogued,
    LockRefusalSamples.catalogued,
    WireFaultSamples.catalogued,
    DetachRefusalSamples.catalogued,
  ]
}
