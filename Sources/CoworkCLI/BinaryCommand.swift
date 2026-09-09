import ArgumentParser

public struct BinaryCommand: AsyncParsableCommand {
  public static let configuration = CommandConfiguration(
    commandName: "cowork",
    abstract: "Dispatch work to other agents and watch it.",
    version: "0.2.0",
    subcommands: [
      ConnectCommand.self,
      StdioCommand.self,
      ServeCommand.self,
      WorkerCommand.self,
      MonitorCommand.self,
      HistoryCommand.self,
      DaemonCommand.self,
      StopCommand.self,
      StatusCommand.self,
    ],
    defaultSubcommand: ConnectCommand.self,
  )
  public init() {}
}
