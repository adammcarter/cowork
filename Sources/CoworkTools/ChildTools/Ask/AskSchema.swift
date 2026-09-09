import CoworkToolKit

enum AskSchema {
  static let value = WriteSchema.make(
    name: "ask_parent",
    family: .child,
    description: """
    Ask the parent a question and wait for its answer. Returns answer and question-id. Child
    identity comes from the tool environment.
    """,
    properties: [
      "question": ["type": "string"],
    ],
    required: ["question"],
  )
}
