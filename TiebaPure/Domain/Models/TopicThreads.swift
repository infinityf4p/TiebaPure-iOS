import Foundation

/// The header of one 话题 (topic): what a 话题榜 row shows, plus the counts the
/// topic page adds above its thread feed.
struct TopicInfo: Equatable, Sendable {
    var id: Int64
    var name: String
    var summary: String
    var discussCount: Int
    var browseCount: Int
    var imageURL: URL?

    var discussCountText: String { TiebaCountText.text(discussCount) }

    var browseCountText: String { TiebaCountText.text(browseCount) }
}

/// One page of a 话题's thread feed.
///
/// The service pages by cursor, not by number: `pn` and `offset` alone answer
/// error 300000 ("param invalid"), and only `last_id` — the previous page's last
/// feed id — moves the feed forward, so `nextCursor` carries it.
struct TopicThreadPage: Equatable, Sendable {
    /// Only the first page carries the header.
    var info: TopicInfo?
    var threads: [ThreadSummary]
    var hasMore: Bool
    var nextCursor: String

    static let empty = TopicThreadPage(info: nil, threads: [], hasMore: false, nextCursor: "")
}

enum TopicPagePolicy {
    static let pageSize = 20
}

/// A cursor which has already been consumed is an end marker, even if the
/// server still claims has_more. Empty filtered pages offer manual continuation.
struct TopicFeed {
    private(set) var threads: [ThreadSummary] = []
    private(set) var nextCursor = ""
    private(set) var page = 0
    private(set) var addedRows = false
    private var visitedCursors: Set<String> = []
    var hasMore: Bool { !nextCursor.isEmpty }

    mutating func accept(_ result: TopicThreadPage, replacing: Bool) {
        if replacing { self = TopicFeed() }
        var seen = Set(threads.map(\.id))
        let startCount = threads.count
        for row in result.threads where row.id > 0 && seen.insert(row.id).inserted {
            if TiebaContentFilter.shouldKeep(thread: row) { threads.append(row) }
        }
        addedRows = threads.count > startCount
        let cursor = result.nextCursor.trimmingCharacters(in: .whitespacesAndNewlines)
        nextCursor = result.hasMore && !cursor.isEmpty && visitedCursors.insert(cursor).inserted
            ? cursor : ""
        page += 1
    }

    mutating func applyBlocklist() {
        threads.removeAll { !TiebaContentFilter.shouldKeep(thread: $0) }
    }
}
