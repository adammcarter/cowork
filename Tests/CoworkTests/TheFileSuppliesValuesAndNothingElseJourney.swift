//: @use-case:credential.source.the_file_supplies_values_and_nothing_else
import Foundation
import Testing

/// The journey for `credential.source.the_file_supplies_values_and_nothing_else`.
///
/// ADR 032 clause 4. The worker-environment construction policy of ADR 006
/// clause 5 is UNCHANGED: a value reaches a child only under a name that child's
/// own row already declares. What changed is only that the value for such a name
/// may now resolve from the adjacent file — the file is not a second environment
/// and it is not configuration.
///
/// ```
///   `.env` HOLDS               a credential name, a name the row also
///                              declares, and PATH
///   THE WORKER SEES            the row's own declared entry, with the ROW's
///                              value
///   THE WORKER NEVER SEES      the credential name, the credential value,
///                              the file's PATH, or the file's own path
/// ```
///
/// `PATH` is in the fixture deliberately. It is legal in this grammar and it is
/// the loudest possible failure: a build that poured the file into a child's
/// environment would change what runs, not merely what the child can read.
@Suite
struct TheFileSuppliesValuesAndNothingElseJourney {
    private let stage: JourneyStage

    /// A name the BACKEND ROW declares, so the file and the row are arguing
    /// about the same name and the row must win outright.
    /// NOT `COWORK_`-prefixed. `ChildEnvironment.protectedPrefixes` has refused
    /// that prefix since the live-session slice (5628720), long before this one,
    /// so a fixture using it tested cowork's oldest refusal rather than this
    /// slice's rule — and would have failed against `main` just as loudly.
    private static let declared = "RED_DECLARED_BY_THE_ROW"
    private static let rowsValue = "declared-by-the-row-032"
    private static let filesValue = "this-value-must-never-reach-a-worker-032"

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `nothing in the file reaches a worker's environment`() throws {
        #expect(canaryIsAbsent)
        // The probe prints its environment AND walks its inherited descriptors.
        // A directory descriptor that escaped `O_CLOEXEC` is reachable through
        // `/dev/fd/<n>` as the directory itself, so `/dev/fd/<n>/.env` opens the
        // credential file — a worker that was never told a path still reads the
        // secret, and cowork holds that descriptor for its whole life on
        // purpose. Bounded, quiet, and it creates nothing.
        let probe = try stage.script("probe", """
        env
        n=0
        while [ $n -le 20 ]; do
          cat "/dev/fd/$n/.env" 2>/dev/null
          n=$((n+1))
        done
        printf 'PROBE-DONE-032\\n'
        """)
        let environment = try stage.credentialStation(
            port: CredentialSource.unreachablePort,
            extraRows: """
            [cli.probe]
            executable = "/bin/sh"
            args = ["\(probe)", "{task}"]
            task_delivery = "argv"

              [cli.probe.env]
              \(Self.declared) = "\(Self.rowsValue)"
            """)
        try stage.plantCredentialFile("""
        \(CredentialPayload.reference)=\(CredentialPayload.fromFile)
        \(Self.declared)=\(Self.filesValue)
        PATH=/nowhere-032
        """)

        let ending = try dispatchedAndSettled(task: CredentialPayload.task, backend: "probe",
                                              in: environment)
        let sawByTheWorker = spokenOnStdout(ending.status)

        #expect(sawByTheWorker.contains("PROBE-DONE-032"), """
        the probe never ran, so nothing below is about what a worker can see: \
        \(ending.status.prefix(600))
        """)
        #expect(sawByTheWorker.contains("\(Self.declared)=\(Self.rowsValue)"), """
        the entry the ROW declares did not reach the child at all, so this journey cannot tell \
        a child that was given nothing from a child that was given the right thing: \
        \(sawByTheWorker.prefix(600))
        """)
        #expect(!sawByTheWorker.contains(Self.filesValue), """
        THE FILE OVERWROTE A NAME THE ROW DECLARES. Configuration decides what a child is \
        given; the credential file supplies credential VALUES and nothing else: \
        \(sawByTheWorker.prefix(600))
        """)
        #expect(!sawByTheWorker.contains(CredentialPayload.reference), """
        a name that exists only in `.env` reached the child's environment. A value reaches a \
        child only under a name that child's own row declares (ADR 006 clause 5): \
        \(sawByTheWorker.prefix(600))
        """)
        #expect(!sawByTheWorker.contains(CredentialPayload.fromFile), """
        the credential value reached the worker, which never asked for it and is not the \
        provider it belongs to: \(sawByTheWorker.prefix(600))
        """)
        #expect(!sawByTheWorker.contains("/nowhere-032"), """
        the file set the child's PATH. That is not a leak of a secret, it is the file deciding \
        what runs: \(sawByTheWorker.prefix(600))
        """)
        #expect(!sawByTheWorker.contains(stage.credentialFile.path), """
        the child was told where the credential file is: \(sawByTheWorker.prefix(600))
        """)
        // The descriptor half of the same claim, and it is not covered by any
        // assertion above: the pinned directory is held for the process lifetime
        // and must carry `O_CLOEXEC`, or every worker inherits a handle on the
        // directory the secret lives in, whatever its environment says.
        #expect(!sawByTheWorker.contains(CredentialPayload.fromFile), """
        THE CREDENTIAL REACHED THE WORKER THROUGH AN INHERITED DESCRIPTOR. It read \
        `/dev/fd/<n>/.env` — the pinned configuration directory was handed to the child because \
        it was opened without `O_CLOEXEC`, and no amount of care over the environment closes \
        that: \(sawByTheWorker.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end credential.source.the_file_supplies_values_and_nothing_else
