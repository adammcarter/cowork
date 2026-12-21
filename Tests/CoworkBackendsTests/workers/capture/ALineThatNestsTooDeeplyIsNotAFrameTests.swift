import CoworkConfig
import Foundation
import Testing
import TestSupport
@testable import CoworkBackends

@Suite("workers.capture.a-line-that-nests-too-deeply-is-not-a-frame")
struct ALineThatNestsTooDeeplyIsNotAFrameTests {
  // @use-case:workers.capture.a-line-that-nests-too-deeply-is-not-a-frame#unit-tests.a-deep-catalogue-is-malformed
  @Test func `a deep catalogue is malformed`() async throws {
    let body = "{\"data\":[{\"id\":\"m\",\"value\":\(NestedJSON.arrays(100))}]}"
    let http = MockCatalogueHTTP { _ in CatalogueHTTPReply(status: 200, body: Data(body.utf8)) }
    let rows = try await BackendFixtures.service(http: http).models(
      BackendFixtures.provider(),
      backend: "p",
    )
    #expect(rows.first?.fault == .malformedBody)
  }

  // @use-case:end workers.capture.a-line-that-nests-too-deeply-is-not-a-frame#unit-tests.a-deep-catalogue-is-malformed

  // @use-case:workers.capture.a-line-that-nests-too-deeply-is-not-a-frame#unit-tests.a-deep-program-line-is-passed-over
  @Test func `a deep program line is passed over`() throws {
    var conversation = BackendRPC()
    let deep = "{\"id\":0,\"result\":{},\"value\":\(NestedJSON.objects(60))}\n"
    _ = try conversation.accept(Data(deep.utf8))
    #expect(conversation.shouldAsk)
    conversation = BackendRPC()
    _ = try conversation.accept(Data("{\"id\":0,\"result\":\(NestedJSON.objects(100))}\n".utf8))
    #expect(!conversation.shouldAsk)
    _ = try conversation.accept(Data("{\"id\":0,\"result\":{}}\n".utf8))
    #expect(conversation.shouldAsk)
  }

  // @use-case:end workers.capture.a-line-that-nests-too-deeply-is-not-a-frame#unit-tests.a-deep-program-line-is-passed-over

  // @use-case:workers.capture.a-line-that-nests-too-deeply-is-not-a-frame#unit-tests.a-deep-completion-is-not-json
  @Test func `a deep completion is not JSON`() {
    let body = #"{"choices":[{"message":{"role":"assistant","content":"answer"}}],"#
      + "\"value\":\(NestedJSON.objects(100))}"
    guard case let .violation(word) = EndpointCompletion.validated(
      Data(body.utf8), kind: .openAICompatible,
    ) else {
      Issue.record("a deep body was read as a completion")
      return
    }
    #expect(word == "body_is_not_json")
  }
  // @use-case:end workers.capture.a-line-that-nests-too-deeply-is-not-a-frame#unit-tests.a-deep-completion-is-not-json
}
