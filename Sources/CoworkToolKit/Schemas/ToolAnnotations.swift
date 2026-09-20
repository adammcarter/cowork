/// The annotations block both schemas emit, built once so they cannot drift.
///
/// The title and the four hints are what a host reads to decide how to show a
/// tool and what to auto-approve, and they are per tool rather than per family
/// — see `ToolBehaviour`. A name with no entry keeps the family's defaults,
/// which is how a role template gets sensible hints without cowork knowing
/// anything about it.
package func annotations(name: String, default fallback: ToolBehaviour) -> JSON {
  let behaviour = ToolBehaviour.of(name) ?? fallback
  return [
    "title": .string(ToolTitle.of(name) ?? name),
    "readOnlyHint": .bool(behaviour.readOnly),
    "destructiveHint": .bool(behaviour.destructive),
    "idempotentHint": .bool(behaviour.idempotent),
    "openWorldHint": .bool(behaviour.openWorld),
  ]
}
