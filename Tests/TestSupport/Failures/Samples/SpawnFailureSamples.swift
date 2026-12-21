import CoworkFailures
import CoworkWorkers

/// Every case of SpawnFailure, built with a detail.
public enum SpawnFailureSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case noSuchExecutable, imageNotAbsolute, noSuchDirectory, nulByte, failed
  }

  public static func kind(of failure: SpawnFailure) -> Kind {
    switch failure {
    case .noSuchExecutable: .noSuchExecutable
    case .imageNotAbsolute: .imageNotAbsolute
    case .noSuchDirectory: .noSuchDirectory
    case .nulByte: .nulByte
    case .failed: .failed
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> SpawnFailure {
    switch kind {
    case .noSuchExecutable: .noSuchExecutable(detail)
    case .imageNotAbsolute: .imageNotAbsolute(detail)
    case .noSuchDirectory: .noSuchDirectory(detail)
    case .nulByte: .nulByte
    case .failed: .failed(detail)
    }
  }
}
