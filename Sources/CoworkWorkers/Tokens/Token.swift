/// The words in a row's values that cowork fills in at dispatch.
///
/// A closed set. `{task}` is in it so that a row can be checked for carrying
/// it, but it is never filled by substitution: the task goes into exactly one
/// argument or onto stdin as a whole, never spliced into text.
public enum Token: String, CaseIterable, Sendable, Hashable {
  case model = "{model}"
  case effort = "{effort}"
  case workspace = "{workspace}"
  case task = "{task}"
  case resume = "{resume}"
  case standingFile = "{standing_file}"
  case mcpConfig = "{mcp_config}"
  case mcpName = "{mcp_name}"
  case mcpCommand = "{mcp_command}"
  case mcpArguments = "{mcp_arguments}"
  case mcpEnvKey = "{mcp_env_key}"
  case mcpEnvValue = "{mcp_env_value}"

  /// Every token that appears in `text`, in order of first appearance.
  public static func found(in text: String) -> [Token] {
    var seen: [Token] = []
    for match in text.matches(of: /\{[a-z_]+\}/) {
      if let token = Token(rawValue: String(match.output)), !seen.contains(token) {
        seen.append(token)
      }
    }
    return seen
  }
}
