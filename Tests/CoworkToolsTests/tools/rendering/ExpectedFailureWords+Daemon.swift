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
    "DaemonRefusal": [
      "cancelNotOwned": refused("cancel.not_owned"),
      "cancelNotLive": refused("cancel.not_live"),
      "taskMalformedID": refused("task.malformed_id"),
      "taskNoSuchDispatch": refused("task.no_such_dispatch"),
      "taskUnknown": refused("task.unknown"),
      "taskUnreadable": fault("task.unreadable", text: true),
      "launchRefused": refused("launchRefused"),
      "cursorInvalid": refused("cursorInvalid", text: true),
      "answerTooLarge": fault("answerTooLarge"),
      "backendUnavailable": refused("backend.unavailable"),
      "invalidSelection": refused("project.invalid_selection"),
      "requestMalformed": refused("request.malformed", text: true),
      "stopping": fault("daemon.stopping"),
      "retiring": fault("daemon.retiring", text: true),
      "alreadyHeld": refused("dispatch.already_held"),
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
