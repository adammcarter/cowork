//: @use-case:binary.install.skills_reach_every_agent_host
import Foundation
import Testing
import TestSupport

/// The real installer, run against a real archive and a home of its own.
///
/// Nothing here is faked but the binary inside the archive. What is under test
/// is what the installer does to a filesystem — which links it makes, which it
/// leaves, what it prints and what it exits with — and a stand-in for any of
/// that would prove the stand-in agreed with itself. The home is a temporary
/// directory, so no test can touch the real one.
@Suite("binary.install.skills_reach_every_agent_host")
struct InstallsSkillsIntoEveryAgentHostTests {
  @Test func `the installer parses under the bash macOS ships`() throws {
    let process = Process()
    process.executableURL = URL(filePath: "/bin/bash")
    process.arguments = ["-n", PackageRoot.script("install.sh")]
    let pipe = Pipe()
    process.standardError = pipe
    try process.run()
    let message = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()

    // Parsed, not run: a syntax error in a branch nothing exercises is still a
    // syntax error for the person whose machine takes that branch.
    #expect(process.terminationStatus == 0, "\(message)")
  }

  @Test func `every shipped skill is linked into each present host and resolves`() throws {
    let home = try Home(hosts: [".claude", ".copilot"])
    let archive = try home.archive(skills: ["cowork-one", "cowork-two"])

    let result = try home.install(archive)

    #expect(result.status == 0, "\(result.output)")
    for host in [".claude/skills", ".copilot/skills"] {
      for skill in ["cowork-one", "cowork-two"] {
        #expect(home.isLink("\(host)/\(skill)"), "\(host)/\(skill) is a link")
        #expect(home.exists("\(host)/\(skill)/SKILL.md"), "\(host)/\(skill) resolves")
      }
    }
  }

  @Test func `a host that is not present gets nothing created for it`() throws {
    let home = try Home(hosts: [".claude"])
    let archive = try home.archive(skills: ["cowork-one"])

    _ = try home.install(archive)

    for absent in [".copilot", ".agents", ".config/opencode", ".codex", ".grok"] {
      #expect(!home.exists(absent), "\(absent) was created for a host that is not here")
    }
  }

  @Test func `Grok and Codex share one folder, and either is enough to make it`() throws {
    for marker in [".codex", ".grok", ".agents"] {
      let home = try Home(hosts: [marker])
      _ = try home.install(home.archive(skills: ["cowork-one"]))

      #expect(home.isLink(".agents/skills/cowork-one"), "\(marker) alone links .agents/skills")
    }
  }

  @Test func `a real directory or a foreign link under a skill's name is left alone and named`()
    throws
  {
    let home = try Home(hosts: [".claude"])
    try home.write("mine", to: ".claude/skills/cowork-one/SKILL.md")
    try home.link(".claude/skills/cowork-two", to: "/tmp")

    let result = try home.install(home.archive(skills: ["cowork-one", "cowork-two"]))

    #expect(result.status == 0, "\(result.output)")
    #expect(try home.read(".claude/skills/cowork-one/SKILL.md") == "mine")
    #expect(!home.isLink(".claude/skills/cowork-one"))
    #expect(home.destination(".claude/skills/cowork-two") == "/tmp")
    #expect(result.output.contains("left") && result.output.contains("cowork-one"))
    #expect(result.output.contains("cowork-two"))
  }

  @Test func `installing again changes nothing`() throws {
    let home = try Home(hosts: [".claude"])
    let archive = try home.archive(skills: ["cowork-one", "cowork-two"])
    _ = try home.install(archive)
    let before = home.destination(".claude/skills/cowork-one")

    let again = try home.install(archive)

    #expect(again.status == 0, "\(again.output)")
    #expect(home.destination(".claude/skills/cowork-one") == before)
    #expect(home.exists(".claude/skills/cowork-two/SKILL.md"))
  }

  @Test func `a skill the next release drops loses its link and its copy`() throws {
    let home = try Home(hosts: [".claude"])
    _ = try home.install(home.archive(skills: ["cowork-one", "cowork-two"], name: "v1"))

    let next = try home.install(home.archive(skills: ["cowork-one"], name: "v2"))

    #expect(next.status == 0, "\(next.output)")
    #expect(home.exists(".claude/skills/cowork-one/SKILL.md"))
    #expect(!home.isLink(".claude/skills/cowork-two"), "the dropped skill's link is gone")
    #expect(!home.exists(".cowork/skills/cowork-two"), "and so is its copy")
  }

  @Test func `a link an earlier install left is refreshed rather than stranded`() throws {
    let home = try Home(hosts: [".claude"])
    // What an earlier install made: a link straight into ~/.cowork/skills.
    try home.link(".claude/skills/cowork-one", to: home.path(".cowork/skills/cowork-one"))

    _ = try home.install(home.archive(skills: ["cowork-one"]))

    #expect(home.exists(".claude/skills/cowork-one/SKILL.md"), "it resolves again")
  }

  @Test func `no skills at all still installs the binary and links nothing`() throws {
    let home = try Home(hosts: [".claude"])

    let result = try home.install(home.archive(skills: ["cowork-one"]), flags: ["--no-skills"])

    #expect(result.status == 0, "\(result.output)")
    #expect(home.exists(".cowork/bin/cowork"), "the binary is installed")
    #expect(!home.exists(".claude/skills"), "and nothing was linked")
  }

  @Test func `an archive with no skills installs cleanly`() throws {
    let home = try Home(hosts: [".claude"])

    let result = try home.install(home.archive(skills: []))

    #expect(result.status == 0, "\(result.output)")
    #expect(home.exists(".cowork/bin/cowork"))
    #expect(result.output.contains("no skills"))
  }

  @Test func `a home with no agent host at all is not an error`() throws {
    let home = try Home(hosts: [])

    let result = try home.install(home.archive(skills: ["cowork-one"]))

    #expect(result.status == 0, "\(result.output)")
    #expect(home.exists(".cowork/skills/cowork-one/SKILL.md"), "they are still kept beside it")
  }

  @Test func `a clean install exits zero and says to start a new session`() throws {
    let home = try Home(hosts: [".claude"])

    let result = try home.install(home.archive(skills: ["cowork-one"]))

    // The exit status is asserted on its own because the closing notice runs
    // after everything succeeded, and a step there that fails ends the
    // installer with a failing status and nothing to say why — which is exactly
    // what a `pgrep` that found nothing did to it, once.
    #expect(result.status == 0, "\(result.output)")
    #expect(result.output.contains("new agent session"))
  }

  @Test func `a cowork process from before the install is named, with what to do`() async throws {
    let home = try Home(hosts: [".claude"])
    let earlier = try await home.startEarlierInstall()
    defer { earlier.terminate() }

    let result = try home.install(home.archive(skills: ["cowork-one"]))

    #expect(result.status == 0, "\(result.output)")
    #expect(result.output.contains("1 cowork process"), "\(result.output)")
    #expect(result.output.contains("Restart"))
  }

  @Test func `signed in to GitHub the release is fetched through gh, so a private repository works`(
  )
    throws
  {
    let home = try Home(hosts: [".claude"])
    let archive = try home.archive(skills: ["cowork-one"])
    // curl is made to fail: an anonymous request is what a private repository
    // answers with a 404, so passing here means gh did the fetching.
    let path = try home.stubs(archive: archive, signedIn: true, curlWorks: false)

    let result = try home.download(environment: ["PATH": path])

    #expect(result.status == 0, "\(result.output)")
    #expect(result.output.contains("through gh"), "\(result.output)")
    #expect(home.exists(".claude/skills/cowork-one/SKILL.md"))
  }

  @Test func `not signed in and finding nothing, the person is told how to sign in`() throws {
    let home = try Home(hosts: [".claude"])
    let archive = try home.archive(skills: ["cowork-one"])
    let path = try home.stubs(archive: archive, signedIn: false, curlWorks: false)

    let result = try home.download(environment: ["PATH": path])

    #expect(result.status != 0)
    #expect(result.output.contains("gh auth login"), "\(result.output)")
    #expect(!home.exists(".cowork/bin/cowork"), "nothing was half-installed")
  }
}

// MARK: - Helpers

private extension InstallsSkillsIntoEveryAgentHostTests {
  struct Outcome {
    let status: Int32
    let output: String
  }

  /// A home directory of the test's own, with some agent hosts already in it.
  struct Home {
    private let root: TemporaryRoot
    private var url: URL {
      root.url
    }

    init(hosts: [String]) throws {
      root = try TemporaryRoot()
      for host in hosts {
        try FileManager.default.createDirectory(
          at: root.url.appending(path: host),
          withIntermediateDirectories: true,
        )
      }
    }

    func path(_ relative: String) -> String {
      url.appending(path: relative).path
    }

    func exists(_ relative: String) -> Bool {
      FileManager.default.fileExists(atPath: path(relative))
    }

    func isLink(_ relative: String) -> Bool {
      (try? FileManager.default.destinationOfSymbolicLink(atPath: path(relative))) != nil
    }

    func destination(_ relative: String) -> String? {
      try? FileManager.default.destinationOfSymbolicLink(atPath: path(relative))
    }

    func read(_ relative: String) throws -> String {
      try String(contentsOfFile: path(relative), encoding: .utf8)
    }

    func write(_ text: String, to relative: String) throws {
      let file = url.appending(path: relative)
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(),
        withIntermediateDirectories: true,
      )
      try text.write(to: file, atomically: true, encoding: .utf8)
    }

    func link(_ relative: String, to target: String) throws {
      let file = url.appending(path: relative)
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(),
        withIntermediateDirectories: true,
      )
      try FileManager.default.createSymbolicLink(atPath: file.path, withDestinationPath: target)
    }

    /// A release archive: `bin/cowork` reporting a version, and these skills.
    func archive(skills: [String], name: String = "release") throws -> String {
      let staging = url.appending(path: "staging-\(name)")
      let bin = staging.appending(path: "bin")
      try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
      let binary = bin.appending(path: "cowork")
      try "#!/bin/sh\necho 9.9.9\n".write(to: binary, atomically: true, encoding: .utf8)
      try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
      var members = ["bin"]
      if !skills.isEmpty {
        members.append("skills")
      }
      for skill in skills {
        let folder = staging.appending(path: "skills/\(skill)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "---\nname: \(skill)\ndescription: x\n---\n".write(
          to: folder.appending(path: "SKILL.md"),
          atomically: true,
          encoding: .utf8,
        )
      }
      let file = url.appending(path: "\(name).tar.gz")
      let tar = Process()
      tar.executableURL = URL(filePath: "/usr/bin/tar")
      tar.arguments = ["-czf", file.path, "-C", staging.path] + members
      try tar.run()
      tar.waitUntilExit()
      try #require(tar.terminationStatus == 0)
      return file.path
    }

    /// Runs the real installer against this home and this archive.
    func install(_ archive: String, flags: [String] = []) throws -> Outcome {
      try run(arguments: ["--from", archive] + flags, environment: [:])
    }

    /// Runs the real installer in its default mode: it goes and gets a release.
    func download(environment: [String: String]) throws -> Outcome {
      try run(arguments: [], environment: environment)
    }

    /// A directory of stand-in `gh` and `curl`, put first on PATH. Nothing on
    /// the network is reached, so what is proven is which of the two the
    /// installer chose and what it said when neither could help.
    func stubs(archive: String, signedIn: Bool, curlWorks: Bool) throws -> String {
      let bin = url.appending(path: "stubs")
      try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
      let gh = """
      #!/bin/sh
      case "$1 $2" in
        "auth status") exit \(signedIn ? 0 : 1) ;;
        "release view") echo v9.9.9; exit 0 ;;
        "release download")
          while [ $# -gt 0 ]; do [ "$1" = --dir ] && dir="$2"; shift; done
          cp "\(archive)" "$dir/cowork-9.9.9-macos-arm64.tar.gz"
          exit 0 ;;
      esac
      exit 1
      """
      let curl = curlWorks ? "#!/bin/sh\nexit 0\n" : "#!/bin/sh\nexit 22\n"
      for (name, body) in [("gh", gh), ("curl", curl)] {
        let file = bin.appending(path: name)
        try body.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
      }
      return bin.path + ":" + (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin")
    }

    private func run(arguments: [String], environment overrides: [String: String]) throws
      -> Outcome
    {
      let process = Process()
      // The bash a person has on a stock Mac, not whichever the tester's PATH
      // finds first. macOS ships 3.2 and a developer's machine usually has a
      // newer one earlier on PATH; the installer once parsed on the second and
      // was a syntax error on the first, and nothing here ran it there.
      process.executableURL = URL(filePath: "/bin/bash")
      process.arguments = [PackageRoot.script("install.sh")] + arguments
      var environment = ProcessInfo.processInfo.environment
      environment["HOME"] = url.path
      environment["COWORK_PREFIX"] = path(".cowork")
      environment.removeValue(forKey: "COWORK_SKILL_DIRS")
      // Never the person's own login: a test that reached GitHub would be one
      // that passed or failed on whose machine it ran.
      environment.removeValue(forKey: "GH_TOKEN")
      for (key, value) in overrides {
        environment[key] = value
      }
      process.environment = environment
      let pipe = Pipe()
      process.standardOutput = pipe
      process.standardError = pipe
      try process.run()
      let data = pipe.fileHandleForReading.readDataToEndOfFile()
      process.waitUntilExit()
      return Outcome(
        status: process.terminationStatus,
        output: String(decoding: data, as: UTF8.self),
      )
    }

    /// A process running from an earlier install of this home — what a client
    /// that connected before the installer ran looks like from outside.
    func startEarlierInstall() async throws -> Process {
      let bin = url.appending(path: ".cowork/bin")
      try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
      let binary = bin.appending(path: "cowork")
      let ready = binary.path + ".ready"
      // It says when it is running rather than being waited for, so the test
      // does not race the installer's look at the process table.
      let script = [
        "#!/bin/sh",
        "[ \"$1\" = --version ] && { echo 0.0.1; exit 0; }",
        ": > \"$0.ready\"",
        "sleep 60",
      ].joined(separator: "\n") + "\n"
      try script.write(to: binary, atomically: true, encoding: .utf8)
      try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
      let process = Process()
      process.executableURL = binary
      process.arguments = ["stdio"]
      process.standardOutput = FileHandle.nullDevice
      process.standardError = FileHandle.nullDevice
      try process.run()
      #expect(
        await eventually { FileManager.default.fileExists(atPath: ready) },
        "the stand-in process never started",
      )
      return process
    }
  }
}

//: @use-case:end binary.install.skills_reach_every_agent_host
