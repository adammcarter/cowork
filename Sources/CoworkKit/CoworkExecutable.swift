import Darwin
import Foundation

/// Where THIS cowork's binary is, asked of the kernel.
///
/// Needed by the dispatcher rather than only by the wire layer, because the
/// server a worker speaks to its parent through IS this binary in another
/// mode — `cowork worker` — and a dispatch that hands a worker that server
/// has to say where it lives. `argv[0]` is not the answer: a daemon that has
/// `chdir("/")` cannot resolve a relative one, and a symlinked install would
/// hand the worker a path that resolves somewhere else tomorrow.
public enum CoworkExecutable {
    public static func path() -> String {
        var size: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &size)
        var buffer = [CChar](repeating: 0, count: Int(size) + 1)
        guard _NSGetExecutablePath(&buffer, &size) == 0 else {
            return URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().path
        }
        return URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath().path
    }
}
