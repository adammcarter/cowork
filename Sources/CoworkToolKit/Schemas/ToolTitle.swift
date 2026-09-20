/// The plain-English name a host shows instead of the wire name.
///
/// `dispatch_start` is the identifier a caller writes; it is not what a person
/// reading a list of sixteen tools wants to see. MCP carries a separate
/// `annotations.title` for exactly this, and a host that has one shows it — so
/// a tool without one is read as its snake_case identifier by default, which
/// is a choice nobody made.
///
/// Titles say what the tool DOES, in the words somebody would use out loud.
/// Where the tool answers something, the title is that question: a list of
/// questions and actions is scannable in a way that a list of nouns is not.
///
/// This is a table rather than a switch because the key is a String, so
/// nothing here can be exhaustive at compile time — a missing entry would
/// silently fall back to the wire name. `EveryToolIsNamedInPlainEnglishTests`
/// is what keeps it complete, by walking the real catalogue and refusing a
/// tool whose title is its own identifier.
package enum ToolTitle {
  package static func of(_ name: String) -> String? {
    titles[name]
  }

  private static let titles: [String: String] = [
    // Sending and steering work.
    "dispatch_start": "Send work to a worker",
    "dispatch_resume": "Carry on from finished work",
    "dispatch_reply": "Answer a worker's question",
    "dispatch_finish": "End a worker's conversation",
    "dispatch_cancel": "Stop a worker",

    // Finding out what is happening.
    "dispatch_status": "How is this worker doing?",
    "dispatch_list": "What work is there?",
    "dispatch_output": "Read what a worker wrote",
    "dispatch_wait": "Wait for something to happen",
    "dispatch_tags": "Which labels are in use?",

    // What this machine can run.
    "backend_list": "Which backends are configured?",
    "backend_models": "Which models can a backend run?",
    "backend_prove": "Check a backend actually works",

    // The worker's own three, talking back to whoever sent it.
    "ask_parent": "Ask whoever sent you",
    "tell_parent": "Tell whoever sent you",
    "finish": "Finish this work",
  ]
}
