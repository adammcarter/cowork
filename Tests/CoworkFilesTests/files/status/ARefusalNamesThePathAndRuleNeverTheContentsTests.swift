import CoworkFiles
import Testing

@Suite("files.status.a-refusal-names-the-path-and-rule-never-the-contents")
struct ARefusalNamesThePathAndRuleNeverTheContentsTests {
  // @use-case:files.status.a-refusal-names-the-path-and-rule-never-the-contents#unit-tests.a-refusal-names-the-path-it-was-given-and-the-rule-that-failed
  @Test(arguments: [
    "not owned by the running user",
    "not a regular lock file or directory",
    "lock parent must be 0700",
  ])
  func `a refusal names the path it was given and the rule that failed`(reason: String) {
    let failure = FileAccessFailure(path: "/somewhere/cowork.lock", reason: reason)

    #expect(failure.description.contains("/somewhere/cowork.lock"))
    #expect(failure.description.contains(reason))
  }

  // @use-case:end files.status.a-refusal-names-the-path-and-rule-never-the-contents#unit-tests.a-refusal-names-the-path-it-was-given-and-the-rule-that-failed

  // @use-case:files.status.a-refusal-names-the-path-and-rule-never-the-contents#unit-tests.the-same-rule-reads-the-same-way-twice
  @Test func `the same rule reads the same way twice`() {
    // A message meant to be recognised rather than parsed: two refusals of one
    // rule are the same string, so a caller can match on it.
    let one = FileAccessFailure(path: "/a", reason: "not owned by the running user")
    let other = FileAccessFailure(path: "/a", reason: "not owned by the running user")

    #expect(one.description == other.description)
  }

  // @use-case:end files.status.a-refusal-names-the-path-and-rule-never-the-contents#unit-tests.the-same-rule-reads-the-same-way-twice

  // @use-case:files.status.a-refusal-names-the-path-and-rule-never-the-contents#unit-tests.a-refusal-carries-nothing-the-file-held
  @Test func `a refusal carries nothing the file held`() {
    // The refusal is built from the path and the rule alone. There is no third
    // thing it could disclose, which is the property rather than an accident:
    // whatever was in the file, readable or not, is not in the message.
    let failure = FileAccessFailure(path: "/a/credentials.toml", reason: "not a regular file")

    #expect(failure.description == "/a/credentials.toml: not a regular file")
    #expect(failure.path == "/a/credentials.toml")
    #expect(failure.reason == "not a regular file")
  }

  // @use-case:end files.status.a-refusal-names-the-path-and-rule-never-the-contents#unit-tests.a-refusal-carries-nothing-the-file-held

  // @use-case:files.status.a-refusal-names-the-path-and-rule-never-the-contents#unit-tests.two-different-paths-under-one-rule-stay-distinguishable
  @Test func `two different paths under one rule stay distinguishable`() {
    let mine = FileAccessFailure(path: "/a", reason: "not owned by the running user")
    let theirs = FileAccessFailure(path: "/b", reason: "not owned by the running user")

    #expect(mine.description != theirs.description)
  }
  // @use-case:end files.status.a-refusal-names-the-path-and-rule-never-the-contents#unit-tests.two-different-paths-under-one-rule-stay-distinguishable
}
