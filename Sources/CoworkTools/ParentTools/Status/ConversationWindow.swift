import CoworkToolKit

// @use-case:tools.child.a-long-conversation-still-answers#window
/// The newest items of one conversation list that fit its byte budget.
///
/// A worker may send 4,096 messages and ask 4,096 questions, and every one of
/// them renders as an item of up to a few hundred bytes, twice that when its
/// text is quotes or backslashes that JSON escapes again. Listed whole, the two
/// lists alone outgrew the answer ceiling and the status answered nothing at
/// all, so each list is held to its own budget, the way a page of dispatches
/// holds each row to a preview.
enum ConversationWindow {
  /// Each list's budget, in bytes of the rendered JSON items plus one separator
  /// each: about a hundred worst-case items, ample for the recent exchange a
  /// parent acts on, and small enough that both lists, a 64 KiB payload and
  /// the status facts, in both views, stay far inside the answer ceiling.
  static let listBytes = 32 * 1024

  /// The newest of `count` items whose rendered sizes fit `listBytes`, oldest
  /// first, with the 1-based number of the first one kept. Only the items kept
  /// are built, newest first, so a long conversation costs what it shows.
  static func newest(
    _ count: Int,
    item: (Int) -> JSON,
  ) -> (items: [JSON], first: Int) {
    var kept: [JSON] = []
    var spent = 0
    var index = count
    while index > 0 {
      let next = item(index)
      let size = ((try? Excerpt.bound(next).bytes().count) ?? listBytes) + 1
      guard spent + size <= listBytes else { break }
      kept.append(next)
      spent += size
      index -= 1
    }
    return (kept.reversed(), index + 1)
  }
}

// @use-case:end tools.child.a-long-conversation-still-answers#window
