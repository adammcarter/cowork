import ArgumentParser
import CoworkCLI
import Darwin
import Foundation

@main
struct Cowork {
  static func main() async {
    await BinaryHost.$isLive.withValue(true) {
      await invoke()
    }
  }

  /// The one place a verb runs with the user's own cowork in reach.
  static func invoke() async {
    do {
      var command = try BinaryCommand.parseInvocation(Array(CommandLine.arguments.dropFirst()))
      if var asynchronous = command as? any AsyncParsableCommand {
        try await asynchronous.run()
      } else {
        try command.run()
      }
    } catch let code as ExitCode {
      exit(code.rawValue)
    } catch let failure as BinaryFailure {
      FileHandle.standardError.write(Data((failure.message + "\n").utf8))
      exit(failure.status)
    } catch {
      // @use-case:binary.surface2.legacy-history#command-line-exit
      let said = CommandLineFailure(error)
      if said.status == 70 {
        let code = BinaryCommand.exitCode(for: error)
        if code.rawValue == 64 || code.rawValue == 0 {
          BinaryCommand.exit(withError: error)
        }
      }
      FileHandle.standardError.write(Data((said.line + "\n").utf8))
      exit(said.status)
      // @use-case:end binary.surface2.legacy-history#command-line-exit
    }
  }
}
