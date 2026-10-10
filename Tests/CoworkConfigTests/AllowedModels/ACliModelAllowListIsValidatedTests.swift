//: @use-case:config.allowed_models.a_cli_model_allow_list_is_validated
import CoworkConfig
import Testing
import TestSupport

@Suite("config.allowed_models.a_cli_model_allow_list_is_validated")
struct ACliModelAllowListIsValidatedTests {
  @Test
  func `a valid list loads and omission keeps existing routes`() throws {
    let limited = try AllowedModelsFixture.configuration()
    #expect(try RouteResolver().resolve("claude/" + AllowedModelsFixture.sonnet, in: limited)
      .model == AllowedModelsFixture.sonnet)
    let unrestricted = try AllowedModelsFixture.configuration(list: nil)
    #expect(try RouteResolver().resolve("claude", in: unrestricted).model == nil)
    #expect(try RouteResolver().resolve("claude/anything", in: unrestricted).model == "anything")
  }

  @Test(arguments: [
    (#""sonnet""#, "list of strings"),
    (#"["sonnet", 1]"#, "list of strings"),
    ("[]", "empty"),
    (#"["sonnet", "sonnet"]"#, "duplicate"),
    (#"[""]"#, "empty"),
  ])
  func `malformed lists name the path and the fault`(_ list: String, _ fault: String) throws {
    let document = try AllowedModelsFixture.document(list: list)
    guard case let .refused(refusals) = V1Loader().load(document) else {
      Issue.record("Malformed allowed_models loaded")
      return
    }
    #expect(refusals.contains {
      $0.path == "cli.claude.allowed_models" && $0.message.contains(fault)
    })
  }

  @Test
  func `a limit requires a way to pass the chosen model`() throws {
    let document = try AllowedModelsFixture.document(modelArguments: false)
    guard case let .refused(refusals) = V1Loader().load(document) else {
      Issue.record("A model limit without model_args loaded")
      return
    }
    #expect(refusals.contains(.requires(at: "cli.claude.allowed_models", other: "model_args")))
  }
}

//: @use-case:end config.allowed_models.a_cli_model_allow_list_is_validated
