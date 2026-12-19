import CoworkToolKit

enum ModelsSchema {
  static let value = WriteSchema.make(
    name: "backend_models",
    family: .utility,
    description: """
    List model catalogues for one backend or all configured backends. Returns count and
    catalogue (a JSON-encoded string of catalogue entries).
    """,
    properties: [
      "backend": ["type": "string"],
    ],
    required: [],
  )
}
