import XCTest
@testable import TiebaPure

final class PaginationTests: XCTestCase {
    private struct Row: Equatable, Identifiable {
        var id: Int
        var liked = false
    }

    func testIndexedRowsRetainIdentityAndOffsetsAcrossListRefresh() {
        var rows = [Row(id: 42), Row(id: 7), Row(id: 19)]
        let displayed = rows.indexedRows
        rows = [Row(id: 8)]
        XCTAssertEqual(displayed.map(\.element.id), [42, 7, 19])
        XCTAssertEqual(displayed.map(\.offset), [0, 1, 2])
        XCTAssertEqual(displayed[1].element.id, 7)
        XCTAssertEqual(displayed.last?.offset, 2)
        XCTAssertEqual(rows.indexedRows.first?.element.id, 8)
        XCTAssertTrue([Row]().indexedRows.isEmpty)
    }

    func testRefreshDropsStaleRowsAndDeduplicatesFirstPageInDisplayOrder() {
        var rows = [Row(id: 1), Row(id: 2)]
        let range = rows.mergePage([Row(id: 2, liked: true), Row(id: 3), Row(id: 2)], replacing: true)
        XCTAssertEqual(range, 0..<2)
        XCTAssertEqual(rows, [Row(id: 2, liked: true), Row(id: 3)])
        XCTAssertTrue(rows.mergePage([], replacing: true).isEmpty)
        XCTAssertTrue(rows.isEmpty)
    }

    func testPaginationKeepsLocalChangesAndOnlyCountsNewIDsOnce() {
        var rows = [Row(id: 3, liked: true)]
        let range = rows.mergePage([Row(id: 3), Row(id: 2), Row(id: 2), Row(id: 1)], replacing: false)
        XCTAssertEqual(range, 1..<3)
        XCTAssertEqual(rows, [Row(id: 3, liked: true), Row(id: 2), Row(id: 1)])
        let repeated = rows.mergePage([Row(id: 2), Row(id: 3)], replacing: false)
        XCTAssertEqual(repeated, 3..<3)
        XCTAssertTrue(LocallyFilteredPaginationPolicy.decision(
            visibleItemCount: repeated.count,
            serverHasMore: true,
            consecutiveHiddenPageCount: 0
        ).shouldAutomaticallyLoadNextPage)
    }

    func testForumAndProfilePagesCanAdvancePastHomeCacheSize() {
        var rows = (1...HomeFeedMerge.maximumItemCount).map { Row(id: $0) }
        let next = Row(id: rows.count + 1)
        XCTAssertTrue(rows.mergePage([next], replacing: false, limit: HomeFeedMerge.maximumItemCount).isEmpty)
        XCTAssertEqual(rows.mergePage([next], replacing: false).count, 1)
        XCTAssertEqual(rows.last, next)
    }
}
