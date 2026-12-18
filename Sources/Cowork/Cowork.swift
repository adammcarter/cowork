import ArgumentParser
import CoworkCLI
import CoworkDaemon
import CoworkRecords
import CoworkTransport
import Darwin
import Foundation

@main
struct Cowork {
  /// The one place the user's own machine is built, and handed to the verb.
  static func main() async {
    do {
      var command = try BinaryCommand.parseInvocation(Array(CommandLine.arguments.dropFirst()))
      if let hosted = command as? any HostedCommand {
        try await hosted.run(on: LocalHost())
      } else if var asynchronous = command as? any AsyncParsableCommand {
        try await asynchronous.run()
      } else {
        try command.run()
      }
    } catch let fault as SocketRefusal {
      FileHandle.standardError.write(Data("cowork: \(fault)\n".utf8))
      exit(74)
    } catch let fault as OutputStoreFailure {
      FileHandle.standardError.write(Data("cowork: \(fault)\n".utf8))
      exit(74)
    } catch let fault as RecordStoreFailure {
      FileHandle.standardError.write(Data("cowork: \(fault)\n".utf8))
      exit(74)
    } catch let fault as ConfigurationFault {
      FileHandle.standardError.write(Data("cowork: \(fault)\n".utf8))
      exit(78)
    } catch let code as ExitCode {
      exit(code.rawValue)
    } catch let failure as BinaryFailure {
      FileHandle.standardError.write(Data((failure.message + "\n").utf8))
      exit(failure.status)
    } catch {
      let code = BinaryCommand.exitCode(for: error)
      if code.rawValue == 64 || code.rawValue == 0 {
        BinaryCommand.exit(withError: error)
      }
      FileHandle.standardError.write(Data("cowork: \(error)\n".utf8))
      exit(70)
    }
  }
}
