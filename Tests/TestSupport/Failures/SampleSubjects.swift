import CoworkContract

/// The ids a failure sample is about: real ones, so a sample is a real value.
public enum SampleSubjects {
  public static let dispatch = DispatchID("d_00000000000000000000000007") ?? {
    var generator = SystemRandomNumberGenerator()
    return DispatchID(minting: &generator, at: 7)
  }()
}
