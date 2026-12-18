extension ExpectedFailureWords {
  static let daemon: [String: [String: Expected]] = [
    "AttachRefusal": [
      "hungUpBeforeSayingWhoItWas": refused("attach.hung_up"),
      "saidTooMuchBeforeItsFirstNewline": refused("attach.no_first_line"),
      "saidSomethingThatIsNotAHello": refused("attach.not_a_hello"),
    ],
    "ConfigurationFault": [
      "whole": fault("configuration.unloadable", text: true),
    ],
    "InheritanceFault": [
      "whole": fault("daemon.inherit_failed", text: true),
    ],
    "DaemonStartFailure": [
      "exited": fault("daemon.start_failed"),
      "unavailable": fault("daemon.unavailable"),
      "spawnFailed": fault("daemon.spawn_failed"),
      "startupFailed": fault("daemon.startup_failed", text: true),
      "executableUnknown": fault("daemon.executable_unknown"),
    ],
    "DaemonControlFailure": [
      "stopTimedOut": fault("daemon.stop_timed_out"),
      "socketUnavailable": fault("socket.unavailable"),
      "connectFailed": fault("socket.connect_failed", text: true),
      "peerUnidentified": fault("daemon.peer_unidentified"),
      "identityUnverified": fault("daemon.identity_unverified"),
      "signalFailed": fault("daemon.signal_failed"),
    ],
    "CommandLineRefusal": [
      "pathInvalid": refused("path.invalid"),
      "rolesUnavailable": fault("roles.unavailable"),
      "workerUnnamed": refused("worker.identity_missing"),
    ],
    "DaemonRefusal": [
      "cancelNotOwned": refused("cancel.not_owned"),
      "cancelNotLive": refused("cancel.not_live"),
      "taskMalformedID": refused("task.malformed_id"),
      "taskNoSuchDispatch": refused("task.no_such_dispatch"),
      "taskUnknown": refused("task.unknown"),
      "taskUnreadable": fault("task.unreadable", text: true),
      "launchRefused": refused("launch.refused"),
      "cursorInvalid": refused("cursor.invalid", text: true),
      "answerTooLarge": fault("answer.too_large"),
      "backendUnavailable": refused("backend.unavailable"),
      "invalidSelection": refused("project.invalid_selection"),
      "requestMalformed": refused("request.malformed", text: true),
      "stopping": fault("daemon.stopping"),
      "retiring": fault("daemon.retiring", text: true),
      "alreadyHeld": refused("dispatch.already_held"),
      "retireInUse": refused("retire.in_use"),
    ],
    "SessionFailure": [
      "taskCancelled": refused("task.cancelled"),
      "daemonUnreachable": fault("daemon.unreachable"),
      "daemonLost": fault("daemon.lost"),
      "workerIdentityMissing": refused("worker.identity_missing"),
      "unexpectedAnswer": fault("daemon.unexpected_answer"),
      "introductionFailed": fault("daemon.introduction_failed", text: true),
    ],
  ]
}
