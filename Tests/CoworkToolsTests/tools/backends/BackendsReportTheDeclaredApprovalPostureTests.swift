import CoworkConfig
import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

/// Which rows run under approval and which do not is the first thing an
/// orchestrator needs, and it needs it before dispatching rather than after.
@Suite("tools.backends.backends-report-the-declared-approval-posture")
struct BackendsReportTheDeclaredApprovalPostureTests {
  // @use-case:tools.backends.backends-report-the-declared-approval-posture#unit-tests.a-cli-entry-carries-the-exact-word-its-row-declared
  @Test(arguments: [
    ApprovalPosture.auto,
    ApprovalPosture.allowList,
    ApprovalPosture.bypass,
  ])
  func `a cli entry carries the exact word its row declared`(
    _ posture: ApprovalPosture,
  ) async throws {
    let rig = try await Self.rig(declaring: posture)
    let backends = try await Self.backends(rig)
    let row = try #require(backends.first { $0["id"] == "c" })
    #expect(row["approval"] == .string(posture.rawValue))
    await rig.close()
  }

  // @use-case:end tools.backends.backends-report-the-declared-approval-posture#unit-tests.a-cli-entry-carries-the-exact-word-its-row-declared

  // @use-case:tools.backends.backends-report-the-declared-approval-posture#unit-tests.an-endpoint-reports-null-rather-than-a-posture-nobody-declared
  @Test func `an endpoint reports null rather than a posture nobody declared`() async throws {
    let rig = try await Self.rig(declaring: .bypass, providers: ["p": Self.provider])
    let backends = try await Self.backends(rig)
    #expect(backends.first { $0["id"] == "c" }?["approval"] == "bypass")
    let endpoint = try #require(backends.first { $0["id"] == "p" })
    #expect(endpoint["kind"] == "provider")
    #expect(endpoint["approval"] == .null)
    await rig.close()
  }

  // @use-case:end tools.backends.backends-report-the-declared-approval-posture#unit-tests.an-endpoint-reports-null-rather-than-a-posture-nobody-declared

  // @use-case:tools.backends.backends-report-the-declared-approval-posture#unit-tests.a-filtered-listing-carries-the-posture-too
  @Test func `a filtered listing carries the posture too`() async throws {
    let rig = try await Self.rig(declaring: .allowList)
    let backends = try await Self.backends(rig, filter: "c")
    #expect(backends.count == 1)
    #expect(backends.first?["approval"] == "allow_list")
    await rig.close()
  }
  // @use-case:end tools.backends.backends-report-the-declared-approval-posture#unit-tests.a-filtered-listing-carries-the-posture-too
}

// MARK: - Helpers

private extension BackendsReportTheDeclaredApprovalPostureTests {
  static var provider: Provider {
    Provider(kind: .anthropic, baseURL: "https://api.example.com")
  }

  static func rig(
    declaring posture: ApprovalPosture,
    providers: [String: any ProviderDescribing] = [:],
  ) async throws -> WriteToolsRig {
    var row = LaunchStage.minimalRow()
    row.approval = posture
    return try await WriteToolsRig.open(stage: DaemonStage(
      afterwards: .loads(MockScriptedConfiguration.oneRow(row, providers: providers)),
    ))
  }

  static func backends(_ rig: WriteToolsRig, filter: String? = nil) async throws -> [JSON] {
    let tool = try #require(writeTools(daemon: rig.client, session: "s")
      .first { $0.name == "backend_list" })
    let arguments: JSON = filter.map { ["backend": .string($0)] } ?? [:]
    return await tool.call(arguments: arguments)
      .value["structuredContent"]["backends"].array ?? []
  }
}
