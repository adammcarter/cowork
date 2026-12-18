import CoworkToolKit

enum BackendsSchema {
  static let value = WriteSchema.make(
    name: "backend_list",
    family: .utility,
    description: """
    Describe configured backends. Returns backends entries with id, kind, model, effort,
    tool_servers, model_listing, available, availability_evidence, declared_servers,
    warnings (each a word, with the driver the row names beside it) and approval — the
    posture a CLI row declared, null for an endpoint.
    """,
    properties: [
      "backend": ["type": "string"],
    ],
    required: [],
  )
}
