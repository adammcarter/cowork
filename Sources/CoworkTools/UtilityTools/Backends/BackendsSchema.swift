import CoworkToolKit

enum BackendsSchema {
  static let value = WriteSchema.make(
    name: "backend_list",
    family: .utility,
    description: """
    Describe configured backends. Returns backends entries with id, kind, model, effort,
    tool_servers, model_listing, available, availability_evidence, declared_servers and
    warnings.
    """,
    properties: [
      "backend": ["type": "string"],
    ],
    required: [],
  )
}
