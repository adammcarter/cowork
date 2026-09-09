import CoworkConfig
import CoworkWorkers

enum RoutedRequest {
  static func make(_ request: LaunchRequest, route: BackendRoute) -> LaunchRequest {
    LaunchRequest(
      id: request.id,
      intent: request.intent,
      origin: request.origin,
      invocation: InvocationRequest(
        task: request.invocation.task,
        model: route.model,
        effort: request.invocation.effort,
        workspace: request.invocation.workspace,
        resume: request.invocation.resume,
        hasStandingText: request.invocation.hasStandingText,
        fallbackWorkingDirectory: request.invocation.fallbackWorkingDirectory,
      ),
      provider: route.provider,
      toolServers: request.toolServers,
      standingText: request.standingText,
      workspaceProvisioned: request.workspaceProvisioned,
      conversation: request.conversation,
      tags: request.tags,
      workers: request.workers,
      attachmentProvenance: request.attachmentProvenance,
      teardown: request.teardown,
      provisionWorkspace: request.provisionWorkspace,
      acknowledgeChangedBackend: request.acknowledgeChangedBackend,
      inheritedStandingPresence: request.inheritedStandingPresence,
      toolServersSpecified: request.toolServersSpecified,
      inheritedIsolatedHome: request.inheritedIsolatedHome,
      inheritedWorkspace: request.inheritedWorkspace,
      workspaceSpecified: request.workspaceSpecified,
      requireProvenInheritance: request.requireProvenInheritance,
      predecessorInheritanceProven: request.predecessorInheritanceProven,
    )
  }
}
