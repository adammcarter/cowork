@testable import CoworkKit
import Foundation
import Testing

/// Two grants are the same grant when they name the same DIRECTORY OBJECT, and
/// a matching pathname is not that.
///
/// **Written because a mutation survived.** `ResolvedWorkspace.==` was reduced
/// to comparing paths alone and the suite stayed green, including
/// `FileSystemWorkspacesTests/tells two different directories apart by
/// identity` — which resolves two grants at two DIFFERENT paths, so path
/// equality separates them without identity ever being consulted. It proves the
/// identities differ; it cannot notice that nothing reads them.
///
/// The case that matters is the one nothing constructed: **one pathname, two
/// different directories.** That is not a contrivance, it is the whole reason
/// `identity` exists —
///
/// ```
///   resolve  /w  ->  path /w, inode 41      the directory the caller meant
///   somebody replaces /w
///   resolve  /w  ->  path /w, inode 77      a different directory, same name
/// ```
///
/// `ResolvedWorkspace`'s own comment says the descriptor exists "to stop
/// mattering what answers to that string now". Equality that reads only the
/// string is the exact claim that comment refuses, and it would report a
/// swapped directory as the same grant.
@Suite
struct OneNameIsNotOneDirectoryTests {

    private func grant(_ path: String, device: UInt64 = 1, inode: UInt64) -> ResolvedWorkspace {
        ResolvedWorkspace(path: path, identity: FileIdentity(device: device, inode: inode))
    }

    @Test func `one pathname naming two different directories is two grants`() {
        // The mutation's whole surface, and the case no test constructed.
        #expect(grant("/w", inode: 41) != grant("/w", inode: 77), """
        two different directories that happen to share a pathname compared EQUAL. Then a \
        directory swapped between one resolution and the next reads as the same grant, and \
        the identity cowork went to the trouble of reading off the descriptor decides nothing.
        """)
    }

    @Test func `a directory on another volume is not the same directory`() {
        // Inode numbers are only unique within a device, so identity is the
        // pair. Comparing the inode alone would make these equal.
        #expect(grant("/w", device: 1, inode: 41) != grant("/w", device: 2, inode: 41),
                "same inode number on a different volume is a different directory")
    }

    @Test func `two resolutions of one directory are the same grant`() {
        // The other direction, so none of the above can be satisfied by an
        // equality that always answers false — which would break every
        // comparison in the product while passing the tests that matter here.
        #expect(grant("/w", inode: 41) == grant("/w", inode: 41),
                "one directory resolved twice is one grant")
    }

    @Test func `the open handle is deliberately not part of the comparison`() {
        // Stated by ResolvedWorkspace and worth pinning: a grant rebuilt from a
        // record has no descriptor, and if the handle counted it could never
        // equal the live grant it describes.
        let live = ResolvedWorkspace(path: "/w", identity: FileIdentity(device: 1, inode: 41))
        let fromRecord = ResolvedWorkspace(path: "/w", identity: FileIdentity(device: 1, inode: 41))

        #expect(live == fromRecord, """
        a grant rebuilt from a record did not equal the live grant it describes. The handle is \
        a resource one process happens to hold, not part of what the value says.
        """)
    }
}
