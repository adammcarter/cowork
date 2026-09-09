import CoworkToolKit

enum ProveSchema {
  static let value = WriteSchema.make(
    name: "backend_prove",
    family: .utility,
    description: """
    Run a backend capability proof that asks a worker to write a file. Returns backend,
    hands, hands-basis, hands-attempts and numbered hands-attempt-N outcomes. This invokes
    the configured backend.
    """,
    properties: [
      "backend": ["type": "string"],
    ],
    required: ["backend"],
  )
}
