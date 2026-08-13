import Foundation

/// A directory a project could be opened in, and its own `cowork.toml`.
///
/// A real directory rather than a string, because every claim in this slice is
/// about WHERE cowork looks: a helper that handed the reader text could not tell
/// "reads the file in this directory" apart from "reads a file in the one
/// above", which is the whole of the location rule.
///
/// A class so `deinit` can take the tree away. A suite here is a struct and gets
/// no teardown of its own, and a journey directory left behind is a directory
/// the next run of the same test might read.
final class ProjectDirectory {
    let root: URL

    init(named name: String = "project-\(UUID().uuidString)") throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    private init(root: URL) {
        self.root = root
    }

    var path: String { root.path }

    /// Where a project file would be, whether or not one is there.
    var projectFilePath: String {
        root.appendingPathComponent("cowork.toml").path
    }

    /// A directory INSIDE this one, which is what makes "and never the parent"
    /// a question that can be asked at all.
    func child(_ name: String) throws -> ProjectDirectory {
        let directory = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return ProjectDirectory(root: directory)
    }

    /// This directory's own `cowork.toml`, written verbatim.
    func writingProjectFile(_ text: String) throws {
        try text.write(to: root.appendingPathComponent("cowork.toml"),
                       atomically: true, encoding: .utf8)
    }

    /// A file somewhere else, and a `cowork.toml` here that is a LINK to it.
    ///
    /// The target sits OUTSIDE the project directory on purpose: a link is only
    /// interesting because it lets something the project does not contain decide
    /// which bytes cowork parses.
    func linkingProjectFile(at target: URL, holding text: String) throws {
        try text.write(to: target, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("cowork.toml"), withDestinationURL: target)
    }

    /// A DIRECTORY where the project file should be. Not a wild case: an
    /// editor, a sync client or a botched `mkdir` all produce it, and reading it
    /// as "no file here" is the fail-open ADR 004 clause 6 forbids.
    func makingProjectFileADirectory() throws {
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("cowork.toml"), withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }
}

// MARK: What a refusal SAID

/// Whatever an error says for itself, however it is typed.
///
/// The tests here assert on what a refusal NAMES and never on which case it is:
/// the builder owns the error surface, and a suite pinned to an enum shape would
/// have to be rewritten by anybody improving it — while the thing that actually
/// matters to an operator, the offending key being in the message, would go
/// unasserted.
func said(_ error: any Error) -> String {
    String(describing: error)
}
