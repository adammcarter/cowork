import CoworkFailures

/// The word and kind every case of every failure type must say, typed from
/// inventory.md and never read from the production `word` switches.
///
/// `holdsText` says whether the case carries text a sample's detail can
/// ride in; a case that does must keep it as its detail.
enum ExpectedFailureWords {
  struct Expected: Sendable {
    let word: String
    let kind: FailureKind
    let holdsText: Bool
  }

  static var typeNames: [String] {
    all.keys.sorted()
  }

  static var all: [String: [String: Expected]] {
    floor.merging(engine) { listed, _ in listed }.merging(daemon) { listed, _ in listed }
      .merging(choices) { listed, _ in listed }
  }

  static let floor: [String: [String: Expected]] = [
    "UnwordedFailure": [
      "whole": fault("failure.unworded", text: true),
    ],
    "FailureAbout": [
      "about": fault("failure.unworded", text: true),
    ],
    "FileAccessFailure": [
      "whole": fault("file.refused", text: true),
    ],
    "CredentialSourceFault": [
      "untrusted": fault("credential_source", text: true),
      "tooLarge": fault("credential_source", text: true),
      "unreadable": fault("credential_source", text: true),
      "malformed": fault("credential_source", text: true),
    ],
    "RouteFailure": [
      "unknown": refused("backend.unknown"),
      "unavailable": refused("backend.unavailable"),
      "malformed": refused("backend.malformed"),
      "providerRequired": refused("backend.provider_required"),
      "providerNotFronted": refused("backend.provider_not_fronted"),
      "modelRequired": refused("backend.model_required"),
      "invalidSelection": refused("project.invalid_selection"),
      "modelNotAllowed": refused("backend.model_not_allowed", text: true),
    ],
    "Malformed": [
      "notTOML": fault("configuration.not_toml", text: true),
    ],
    "RoleFailure": [
      "notOwned": refused("role.not-owned"),
      "malformed": fault("role.malformed"),
      "invalidSlot": refused("role.invalid_slot"),
      "invalidTemplate": fault("role.invalid_template"),
      "unreadable": fault("role.unreadable"),
    ],
    "RecordStoreFailure": [
      "alreadyExists": fault("alreadyExists"),
      "notFound": refused("notFound"),
      "alreadyEnded": refused("alreadyEnded"),
      "alreadyCompleted": refused("alreadyCompleted"),
      "stillRunning": refused("stillRunning"),
      "uncompleted": refused("uncompleted"),
      "custodyHeld": refused("custodyHeld"),
      "unreadable": fault("unreadable", text: true),
      "unwritable": fault("unwritable", text: true),
    ],
    "ConversationFailure": [
      "declarationConflict": refused("declarationConflict"),
      "unknown": refused("unknown"),
      "ended": refused("ended"),
      // Forwards its sample's inner failure: RecordStoreFailure.unreadable.
      "storage": fault("unreadable", text: true),
      "pendingQuestion": refused("pendingQuestion"),
      "wrongQuestion": refused("wrongQuestion"),
      "notAsking": refused("notAsking"),
      "wrongTurn": refused("wrongTurn"),
      "notAwaiting": refused("notAwaiting"),
      "notConversation": refused("notConversation"),
      "alreadyStarted": refused("alreadyStarted"),
      "driverLost": refused("driverLost"),
      "invalidInput": refused("invalidInput"),
      "capacity": refused("capacity"),
      "transferFailed": refused("transferFailed"),
      "predecessorRunning": refused("predecessorRunning"),
      "noContinuation": refused("noContinuation"),
      "launchRefused": refused("launchRefused"),
      "unprovenInheritance": refused("unprovenInheritance"),
      "predecessorTornDown": refused("predecessorTornDown"),
      "backendChanged": refused("backendChanged", text: true),
      "sameDispatch": refused("sameDispatch"),
    ],
    "TaskNoteFailure": [
      "alreadyNoted": refused("task.already_noted"),
      "unknown": refused("task.unknown"),
      "alreadyEnded": refused("task.already_ended"),
      "notAnEnding": refused("task.not_an_ending"),
      "unwritable": fault("task.unwritable", text: true),
      "unreadable": fault("task.unreadable", text: true),
    ],
    "OutputStoreFailure": [
      "noSuchDispatch": refused("notFound"),
      "alreadySealed": fault("output.already_sealed"),
      "notSealed": fault("output.not_sealed"),
      "retentionRefused": fault("output.retention_refused", text: true),
      "unreadable": fault("output.read_failed", text: true),
      "unwritable": fault("output.unwritable", text: true),
    ],
    "OutputCeilingFailure": [
      "negative": fault("retention.negative", text: true),
      "exceedsCommitment": fault("retention.exceeds_commitment", text: true),
    ],
    "SocketRefusal": [
      "pathTooLongForASocket": fault("socket.path_too_long", text: true),
      "theDirectoryIsNotOurs": fault("socket.directory_not_ours", text: true),
      "couldNotMakeTheDirectory": fault("socket.directory_unmakeable", text: true),
      "couldNotTakeTheAddress": fault("socket.address_untaken", text: true),
      "couldNotAccept": fault("socket.accept_failed", text: true),
      "theAdmissionQueueIsFull": fault("socket.admission_full"),
      "connectionRefused": fault("socket.connection_refused", text: true),
    ],
    "FramingRefusal": [
      "aLineTooLongToBeAMessage": refused("frame.too_long"),
      "bytesThatAreNotText": refused("frame.not_text"),
      "notSomethingCoworkSays": refused("frame.not_cowork", text: true),
    ],
    "LockRefusal": [
      "alreadyServed": refused("lock.already_served", text: true),
      "unreachable": fault("lock.unreachable", text: true),
    ],
    "WireFault": [
      "theFarEndHasGone": fault("daemon.unreachable"),
      "theWireHasBeenLetGo": fault("daemon.unreachable"),
      "theKernelRefused": fault("daemon.unreachable", text: true),
      "outboundBudgetExceeded": fault("wire.budget_exceeded"),
    ],
    "DetachRefusal": [
      "couldNotTakeSession": fault("detach.session_untaken", text: true),
      "couldNotSayWhoIsServing": fault("detach.serving_unwritten", text: true),
    ],
  ]

  static func refused(
    _ word: String,
    text: Bool = false,
  ) -> Expected {
    Expected(word: word, kind: .refused, holdsText: text)
  }

  static func fault(
    _ word: String,
    text: Bool = false,
  ) -> Expected {
    Expected(word: word, kind: .fault, holdsText: text)
  }
}
