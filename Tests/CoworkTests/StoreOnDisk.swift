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
final class WindowCatch: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: String?

    var text: String? { lock.withLock { seen } }
    /// The first sighting and no later one: what is under test is that the
    /// window existed, and a second sighting would only overwrite the evidence.
    func keep(_ text: String) { lock.withLock { if seen == nil { seen = text } } }
}

/// Watch the store for a record that says something, and keep the first one
/// that does.
///
/// Some windows open and close inside a single MCP call, so a caller cannot
/// observe them by making another one — by the time it could ask, the state it
/// is asking about is over. Those are caught here, where they genuinely exist.
func watchRecords(under records: URL, forText wanted: String,
                  seconds: TimeInterval = 25) -> WindowCatch {
    let caught = WindowCatch()
    let watcher = Thread {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline, caught.text == nil {
            for directory in dispatchDirectories(under: records) {
                guard let text = try? String(
                    contentsOf: directory.appendingPathComponent("record.json"),
                    encoding: .utf8), text.contains(wanted) else { continue }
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
