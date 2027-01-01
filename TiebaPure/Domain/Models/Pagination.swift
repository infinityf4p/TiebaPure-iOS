import Foundation

extension Array {
    /// Retain the displayed snapshot and its stable offsets without copying
    /// every row into an intermediate array on each SwiftUI update.
    var indexedRows: LazyMapCollection<Indices, (offset: Int, element: Element)> {
        indices.lazy.map { (offset: $0, element: self[$0]) }
    }
}

extension Array where Element: Identifiable {
    /// Keep the first occurrence, including duplicates within one server page.
    /// A refresh takes precedence over old rows. Appending preserves local
    /// state (such as a just-toggled like) on already visible rows.
    /// The returned range counts only rows that actually entered the list.
    @discardableResult
    mutating func mergePage(_ page: [Element], replacing: Bool, limit: Int = .max) -> Range<Int> {
        if replacing { removeAll(keepingCapacity: true) }
        let start = count
        guard start < limit, !page.isEmpty else { return start..<start }
        var seen = Set(lazy.map(\.id))
        reserveCapacity(Swift.min(limit, start + page.count))
        for item in page where seen.insert(item.id).inserted {
            append(item)
            if count == limit { break }
        }
        return start..<count
    }
}

enum TiebaPaginationPolicy {
    static func nextPage(requestedPage: Int, responseCurrentPage: Int) -> Int? {
        let currentPage = max(requestedPage, responseCurrentPage)
        guard currentPage > 0, currentPage < Int(Int32.max) else { return nil }
        return currentPage + 1
    }
}

enum PaginationPrefetchPolicy {
    static func shouldLoadMore(currentIndex: Int, totalCount: Int, threshold: Int = 5) -> Bool {
        guard totalCount > 0, currentIndex >= 0, currentIndex < totalCount else { return false }
        return currentIndex >= max(totalCount - max(threshold, 1), 0)
    }
}

struct LocallyFilteredPaginationDecision: Equatable {
    let consecutiveHiddenPageCount: Int
    let shouldAutomaticallyLoadNextPage: Bool
    let shouldOfferManualContinuation: Bool
}

/// Skip a bounded number of pages hidden by local rules or duplicate IDs.
/// After that, the caller exposes a manual continuation control.
enum LocallyFilteredPaginationPolicy {
    static let automaticPageLimit = 5

    static func decision(
        visibleItemCount: Int,
        serverHasMore: Bool,
        consecutiveHiddenPageCount: Int,
        automaticPageLimit: Int = LocallyFilteredPaginationPolicy.automaticPageLimit
    ) -> LocallyFilteredPaginationDecision {
        guard visibleItemCount <= 0, serverHasMore else {
            return LocallyFilteredPaginationDecision(
                consecutiveHiddenPageCount: 0,
                shouldAutomaticallyLoadNextPage: false,
                shouldOfferManualContinuation: false
            )
        }

        let nextHiddenCount = max(consecutiveHiddenPageCount, 0) + 1
        let resolvedLimit = max(automaticPageLimit, 1)
        return LocallyFilteredPaginationDecision(
            consecutiveHiddenPageCount: nextHiddenCount,
            shouldAutomaticallyLoadNextPage: nextHiddenCount < resolvedLimit,
            shouldOfferManualContinuation: nextHiddenCount >= resolvedLimit
        )
    }
}

enum HomeFeedMerge {
    static let maximumItemCount = 300

    /// A refresh starts the feed over.
    ///
    /// Carrying the previous list over put every thread the reader had
    /// already scrolled past behind the new page, so continuing to scroll
    /// walked straight back into old threads and the next service page was
    /// appended after them. The feed is a recommendation stream, not an
    /// archive: a refresh keeps only what it just received and pagination
    /// then extends that list, which lets the reader keep scrolling into
    /// fresh threads.
    static func replacing(
        with incoming: [ThreadSummary],
        maximumItemCount: Int = HomeFeedMerge.maximumItemCount
    ) -> [ThreadSummary] {
        merge(
            preferred: incoming,
            fallback: [],
            maximumItemCount: maximumItemCount
        )
    }

    static func append(
        existing: [ThreadSummary],
        incoming: [ThreadSummary],
        maximumItemCount: Int = HomeFeedMerge.maximumItemCount
    ) -> [ThreadSummary] {
        merge(
            preferred: existing,
            fallback: incoming,
            maximumItemCount: maximumItemCount
        )
    }

    private static func merge(
        preferred: [ThreadSummary],
        fallback: [ThreadSummary],
        maximumItemCount: Int
    ) -> [ThreadSummary] {
        var items: [ThreadSummary] = []
        items.mergePage(preferred, replacing: true, limit: maximumItemCount)
        items.mergePage(fallback, replacing: false, limit: maximumItemCount)
        return items
    }
}
