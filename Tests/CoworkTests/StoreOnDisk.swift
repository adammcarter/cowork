import Foundation

// What the durability and lifecycle journeys need from the store as it sits on
// disk, in one place.
//
// Reading `record.json` is allowed where the claim under test is about the
// STORE — the store is a documented read surface, and a row about what a later
// reader can find has nowhere else to look. A row about what a CALLER is told is
// driven through MCP instead: the two are different promises, and proving one
// with the other proves neither.
//
// Shared rather than copied because every helper here spells out where a record
// lives, and two spellings would be two journeys able to disagree about what
// they read.

/// Every dispatch directory the store has made, excluding other trusted
/// namespaces (such as provisioned workspaces) that share the records root.
///
/// Hidden names are skipped, exactly as the store's own listing does, so
/// `.epochs` and `.committed` are never mistaken for dispatches.
func dispatchDirectories(under records: URL) -> [URL] {
    let entries = (try? FileManager.default.contentsOfDirectory(
        at: records, includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles])) ?? []
    return entries.filter { entry in
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: entry.path, isDirectory: &isDirectory)
            && isDirectory.boolValue
            && FileManager.default.fileExists(atPath: entry
                .appendingPathComponent("record.json", isDirectory: false).path)
    }
}

func recordFile(of id: String, under records: URL) -> URL {
    records.appendingPathComponent(id).appendingPathComponent("record.json")
}

/// One record as the store wrote it, decoded far enough to read a field off.
func storedRecord(_ id: String, under records: URL) -> [String: Any]? {
    guard let data = try? Data(contentsOf: recordFile(of: id, under: records)),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return nil }
    return object
}

/// The permissions the filesystem is actually enforcing, as the three octal
/// digits a person would say out loud.
func permissions(of path: String) -> Int? {
    (try? FileManager.default.attributesOfItem(atPath: path))?[.posixPermissions] as? Int
}

/// What one journey caught in a window that was over before it could be asked
/// about. Shared between the watching thread and the test, which is why it is a
/// class.
///
/// Every field is behind the lock, so a test that has seen `text` has also seen
/// everything the watching thread did before it. That ordering is the point: a
/// journey whose watcher changes the world reads the RESULT of that change on
/// another thread, and a plain `var` would leave it reading whatever it liked.
final class WindowCatch: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: String?
    private var released = false

    var text: String? { lock.withLock { seen } }
    /// The first sighting and no later one: what is under test is that the
    /// window existed, and a second sighting would only overwrite the evidence.
    func keep(_ text: String) { lock.withLock { if seen == nil { seen = text } } }

    /// The work being watched is over, so there is nothing left to catch.
    func release() { lock.withLock { released = true } }
    var isReleased: Bool { lock.withLock { released } }
}

/// Watch the store for a record that says something, keep the first one that
/// does, and — where a journey needs it — act while that window is still open.
///
/// Some windows open and close inside a single MCP call, so a caller cannot
/// observe them by making another one — by the time it could ask, the state it
/// is asking about is over. Those are caught here, where they genuinely exist.
/// `doing` runs on this thread at the sighting, before the catch is published,
/// which is the only seam a journey has for changing the world BETWEEN two
/// things cowork does.
///
/// `seconds` is a backstop against a thread outliving its test, and passing
/// `nil` removes it in favour of `release()`. It must be `nil` wherever the
/// window is opened by the real binary: a loaded suite queues every record
/// write behind a whole-drive flush, so a wall clock there bounds the WATCHER
/// rather than the window, and expires with the state it came for still on its
/// way. That is not a slow machine to wait out — it is a clock measuring
/// something other than the claim.
func watchRecords(under records: URL, forText wanted: String,
                  seconds: TimeInterval? = 25,
                  doing act: (@Sendable () -> Void)? = nil) -> WindowCatch {
    let caught = WindowCatch()
    let watcher = Thread {
        let backstop = seconds.map { Date().addingTimeInterval($0) }
        while caught.text == nil, !caught.isReleased, backstop.map({ Date() < $0 }) ?? true {
            for directory in dispatchDirectories(under: records) {
                guard let text = try? String(
                    contentsOf: directory.appendingPathComponent("record.json"),
                    encoding: .utf8), text.contains(wanted) else { continue }
                act?()
                caught.keep(text)
                return
            }
            // Tight, because the windows being watched for are measured in the
            // milliseconds a device flush takes. A sleep long enough to be
            // polite is long enough to miss all of them.
            usleep(300)
        }
    }
    watcher.start()
    return caught
}

/// A worker that stays up, writing down itself and the child it started.
///
/// The child is what makes "nothing survived" worth asserting, and both numbers
/// are what let a journey clean up after a cowork that was never given the
/// chance to drain.
func loiteringWorker(recording pids: String, seconds: Int = 120) -> String {
    """
    printf '%s\\n' "$$" > '\(pids)'
    sleep \(seconds) &
    printf '%s\\n' "$!" >> '\(pids)'
    wait
    """
}

/// Stop whatever a journey deliberately orphaned.
///
/// A cowork that was terminated rather than drained leaves its workers running,
/// which is the fact under test — but a suite that walked away from them would
/// leave a `sleep` per run on the machine for as long as it lasts.
func stopSurvivors(_ pids: [pid_t]) {
    for pid in pids where stillRunning(pid) { kill(pid, SIGKILL) }
}
