@testable import CoworkKit
import Foundation
import Testing

/// THE FAMILY A TOOL BELONGS TO, AND THE ONE PICTURE THAT DRAWS IT.
///
/// The names already carry the grouping. This suite is what stops the PICTURE
/// and the NAME drifting apart, which is the whole risk of adding a second
/// expression of one fact: a tool moved between families in one place and not
/// the other is a list where a `backend_*` tool is drawn as work being sent out,
/// and nothing else in the build notices.
///
/// **The families are written out here rather than read from the build.** A
/// suite that asked each tool for its family and then checked that against the
/// tool's own prefix would still pass for a build that derived the family FROM
/// the prefix — which is exactly the implementation this rejected, because a
/// tool added in the wrong family should be a compile error and not a string
/// that happens to agree with itself.
@Suite
struct EveryToolBelongsToAFamilyThatIsDrawnTests {
    /// The thirteen, and which job each does. THE CONTRACT.
    private static let work: Set<String> = [
        "dispatch_start", "dispatch_resume", "dispatch_reply", "dispatch_finish",
        "dispatch_cancel", "dispatch_status", "dispatch_wait", "dispatch_output",
        "dispatch_list", "dispatch_tags",
    ]
    private static let backends: Set<String> = ["backend_list", "backend_models", "backend_prove"]

    @Test(arguments: CoworkTool.allCases)
    func `every tool is in the family this file says it is in`(_ tool: CoworkTool) {
        let expected: CoworkTool.Family = Self.work.contains(tool.name) ? .dispatch : .backend

        #expect(Self.work.contains(tool.name) || Self.backends.contains(tool.name), """
        `\(tool.name)` is served and is in neither list here, so this suite has stopped \
        covering the build. Add it to the family it belongs to.
        """)
        #expect(tool.family == expected, """
        `\(tool.name)` is drawn as \(tool.family.rawValue) work. A picture that disagrees \
        with the name beside it is worse than no picture: the name is what a caller types \
        and the icon is what a person scans by.
        """)
    }

    @Test func `the two families are drawn differently`() {
        #expect(CoworkTool.Family.dispatch.icon != CoworkTool.Family.backend.icon, """
        both families are drawn the same, which is an icon that says nothing at all — the \
        point of drawing them is that a person scanning a list sees two jobs rather than \
        thirteen unrelated words.
        """)
    }

    @Test(arguments: CoworkTool.Family.allCases)
    func `a family's picture is inline text with its type stated`(_ family: CoworkTool.Family) {
        let icon = family.icon

        #expect(icon.drawing.hasPrefix("<svg"), "the drawing is not an SVG: \(icon.drawing)")
        #expect(icon.mimeType == "image/svg+xml")
        #expect(icon.sizes == ["any"], """
        an SVG is every size, and saying so is what stops a client picking one of a set of \
        raster sizes that does not exist: \(icon.sizes)
        """)
        #expect(icon.source.hasPrefix("data:image/svg+xml;base64,"), """
        the icon is served inline, so no image file ships with cowork and no client has to \
        reach a network to render a tool list: \(icon.source.prefix(60))
        """)

        let encoded = String(icon.source.dropFirst("data:image/svg+xml;base64,".count))
        let decoded = String(decoding: Data(base64Encoded: encoded) ?? Data(), as: UTF8.self)
        #expect(decoded == icon.drawing, """
        the URI does not decode back to the drawing this file wrote, so what a client \
        renders is not what a person reading the source sees: \(decoded)
        """)
        #expect(!decoded.lowercased().contains("<script"), """
        an SVG can carry executable JavaScript and the specification warns about exactly \
        that. Cowork's carries none.
        """)
    }
}
