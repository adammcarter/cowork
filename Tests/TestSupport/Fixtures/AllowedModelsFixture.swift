import CoworkConfig
import Foundation

public enum AllowedModelsFixture {
  public static let sonnet = "claude-sonnet-5-5"
  public static let haiku = "claude-haiku-4-5-20251001"
  public static let opus = "claude-opus-5-5"
  public static let allowed = [sonnet, haiku]

  public static func document(
    list: String? = #"["claude-sonnet-5-5", "claude-haiku-4-5-20251001"]"#,
    extra: String = "",
    modelArguments: Bool = true,
  ) throws -> [String: ConfigValue] {
    try TOMLDocumentReader().read("""
    schema = 1
    [cli.claude]
    executable = "/bin/echo"
    args = ["{task}"]
    task_delivery = "argv"
    approval = "auto"
    output = "raw"
    verdict = "exit_code"
    \(modelArguments ? "model_args = [\"--model\", \"{model}\"]" : "")
    \(list.map { "allowed_models = " + $0 } ?? "")
    \(extra)
    """)
  }

  public static func configuration(
    list: String? = #"["claude-sonnet-5-5", "claude-haiku-4-5-20251001"]"#,
    extra: String = "",
  ) throws -> any ConfigurationDescribing {
    switch try V1Loader().load(document(list: list, extra: extra)) {
    case let .loaded(configuration): return configuration
    case let .refused(faults):
      throw NSError(domain: faults.map(\.message).joined(separator: " "), code: 1)
    }
  }
}
