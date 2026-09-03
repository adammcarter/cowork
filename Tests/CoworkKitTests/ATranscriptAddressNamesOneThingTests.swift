import Foundation
import Testing

@testable import CoworkKit

/// The address grammar, held where a transport cannot reach.
///
/// An identifier is MINTED by cowork and supplied by nobody, so the shape check
/// in the parser is a trust boundary rather than tidiness: a segment that could
/// not be an identifier is not an address, and refusing it there means no path
/// is ever built out of a string somebody else chose.
@Suite
struct ATranscriptAddressNamesOneThingTests {
    private let id = DispatchID()

    @Test(arguments: [OutputSource.standardOutput, .standardError])
    func `an address round-trips through its own parser`(source: OutputSource) throws {
        let uri = TranscriptResources.address(of: id, source)
        let parsed = try #require(TranscriptResources.parse(uri))

        #expect(parsed.id == id)
        #expect(parsed.source == source)
        #expect(uri == "cowork://dispatch/\(id.value)/\(source.rawValue)")
    }

    @Test func `the two channels are two addresses`() throws {
        #expect(TranscriptResources.address(of: id, .standardOutput)
            != TranscriptResources.address(of: id, .standardError))
    }

    @Test(arguments: [
        // Another server's namespace.
        "file:///etc/passwd",
        "https://example.invalid/d_x/stdout",
        "cowork://worker/d_00000000-0000-4000-8000-000000000000/stdout",
        // A kind segment this build does not serve.
        "cowork://dispatch",
        "cowork://dispatch/",
        // Too few or too many segments.
        "cowork://dispatch/d_00000000-0000-4000-8000-000000000000",
        "cowork://dispatch/d_00000000-0000-4000-8000-000000000000/stdout/more",
        "cowork://dispatch//stdout",
        // A channel outside the closed vocabulary. There is no merged view, so
        // `all` is a name for something cowork never observed.
        "cowork://dispatch/d_00000000-0000-4000-8000-000000000000/all",
        "cowork://dispatch/d_00000000-0000-4000-8000-000000000000/STDOUT",
        "cowork://dispatch/d_00000000-0000-4000-8000-000000000000/",
        // TRAVERSAL, in the one segment a caller controls. Cowork mints every
        // identifier, so none of these could be one — and nothing is opened to
        // establish that.
        "cowork://dispatch/../../../etc/passwd/stdout",
        "cowork://dispatch/..%2F..%2Fetc/stdout",
        "cowork://dispatch/./stdout",
        "cowork://dispatch/d_not-a-uuid-at-all-really-no/stdout",
        "cowork://dispatch/00000000-0000-4000-8000-000000000000/stdout",
        "",
    ])
    func `a string that could not be an address cowork mints is not one`(uri: String) {
        #expect(TranscriptResources.parse(uri) == nil, "`\(uri)` was read as an address")
    }

    @Test func `every refusal carries a code a client can branch on`() {
        // The distinction, in the number rather than only in the English. A
        // build that answered both with -32602 would send a caller back to
        // re-check its URI grammar over a dispatch that had simply been
        // forgotten; one that answered both -32002 would have them hunting a
        // dispatch over a typo.
        #expect(TranscriptResources.Refused.notAnAddress("x").code == -32602)
        #expect(TranscriptResources.Refused.cursorInvalid("x").code == -32602)
        #expect(TranscriptResources.Refused.noSuchDispatch("x").code == -32002)
        // Cowork failing at its own job, and never the caller's to correct.
        #expect(TranscriptResources.Refused.unreadableRecord("x").code == -32603)
    }

    @Test func `a refusal names what it could not find, and quotes nothing else`() {
        let missing = TranscriptResources.Refused.noSuchDispatch(id.value)
        #expect(missing.message.contains(id.value))

        let malformed = TranscriptResources.Refused.notAnAddress("file:///etc/passwd")
        #expect(malformed.message.contains("cowork://dispatch/<id>/<channel>"), """
        a refusal that does not teach the grammar leaves a caller guessing: \
        \(malformed.message)
        """)
    }

    @Test func `the template's grammar is the grammar this build parses`() throws {
        // The one thing a template can get wrong and nothing else would catch:
        // it teaches a shape the parser does not accept, and every caller that
        // followed it is refused.
        let built = TranscriptResources.template.uriTemplate
            .replacingOccurrences(of: "{id}", with: id.value)
            .replacingOccurrences(of: "{channel}", with: "stderr")
        let parsed = try #require(TranscriptResources.parse(built), """
        the template teaches `\(TranscriptResources.template.uriTemplate)` and this build \
        does not parse what it produces.
        """)
        #expect(parsed.id == id)
        #expect(parsed.source == .standardError)
    }
}
