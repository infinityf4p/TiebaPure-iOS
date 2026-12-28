import Foundation
import XCTest
@testable import TiebaPure

/// Read-only production-network smoke coverage used only at the release gate.
///
/// CI deliberately skips this test because the deterministic fixture suite is the
/// source of truth there. Run it explicitly with `RUN_ANONYMOUS_LIVE_SMOKE=1`.
final class AnonymousLiveSmokeTests: XCTestCase {
    func testAnonymousHotFeedAndTopicCursor() async throws {
        guard ProcessInfo.processInfo.environment["RUN_ANONYMOUS_LIVE_SMOKE"] == "1" else {
            throw XCTSkip("按需验证公开热点和话题。")
        }
        let session = SecureRemoteURLSession.make(
            configuration: Self.sessionConfiguration(),
            redirectScope: .baiduHTTPS
        )
        defer { session.invalidateAndCancel() }
        let api = await TiebaAPI(client: TiebaHTTPClient(session: session))
        let hot = try await api.hotThreads(account: nil, tabCode: HotTab.allCode)
        XCTAssertFalse(hot.threads.isEmpty)
        XCTAssertEqual(Set(hot.threads.map(\.id)).count, hot.threads.count)
        XCTAssertEqual(Set(hot.tabs.map(\.id)).count, hot.tabs.count)
        XCTAssertEqual(Set(hot.topics.map(\.id)).count, hot.topics.count)
        print("Public feed tabs \(hot.tabs.count), topics \(hot.topics.count), threads \(hot.threads.count)")
        let topic = try XCTUnwrap(hot.topics.first)
        var feed = TopicFeed()
        for page in 1...2 {
            let result = try await api.topicThreads(
                account: nil,
                topicID: topic.id,
                topicName: topic.name,
                cursor: feed.nextCursor,
                page: page
            )
            feed.accept(result, replacing: page == 1)
            print("Public topic page \(page), total unique threads \(feed.threads.count)")
            if !feed.hasMore { break }
        }
        XCTAssertFalse(feed.threads.isEmpty)
        XCTAssertEqual(Set(feed.threads.map(\.id)).count, feed.threads.count)
    }

    func testAnonymousForumWithMixedMediaLoadsAuthors() async throws {
        guard ProcessInfo.processInfo.environment["RUN_ANONYMOUS_LIVE_SMOKE"] == "1" else {
            throw XCTSkip("仅在手动启用时读取公开吧页。")
        }
        let session = SecureRemoteURLSession.make(
            configuration: Self.sessionConfiguration(),
            redirectScope: .baiduHTTPS
        )
        defer { session.invalidateAndCancel() }
        let threads = try await TiebaAPI(client: TiebaHTTPClient(session: session))
            .forumThreads(account: nil, forumName: "三国志幻想大陆", page: 1)
        XCTAssertFalse(threads.isEmpty)
        XCTAssertTrue(threads.contains { $0.author.id > 0 && !$0.author.displayName.isEmpty })
    }

    @MainActor
    func testAnonymousTargetedFloorAndAllNestedPages() async throws {
        guard ProcessInfo.processInfo.environment["RUN_ANONYMOUS_LIVE_SMOKE"] == "1" else {
            throw XCTSkip("仅在手动启用时读取公开楼层。")
        }
        let session = SecureRemoteURLSession.make(
            configuration: Self.sessionConfiguration(),
            redirectScope: .baiduHTTPS
        )
        defer { session.invalidateAndCancel() }
        let api = TiebaAPI(client: TiebaHTTPClient(session: session))
        let threadID: Int64 = 9_734_562_888
        let postID: UInt64 = 152_136_707_565
        let page = try await api.threadPage(
            account: nil, threadID: threadID, page: 1, forumID: nil,
            postID: postID, seeLz: false, sortType: .ascending
        )
        let post = try XCTUnwrap(page.posts.first { $0.id == postID })
        XCTAssertEqual(post.floor, 9)
        XCTAssertEqual(post.author.id, page.thread.author.id)
        var replies: [Subpost] = []
        var sizes: [Int] = []
        var next: Int? = 1
        while let number = next, sizes.count < 10 {
            let loaded = try await api.subposts(
                account: nil, threadID: threadID, postID: postID, forumID: page.forum.id, page: number
            )
            sizes.append(loaded.items.count)
            replies.mergePage(loaded.items, replacing: false)
            next = loaded.nextPage
        }
        print("Public nested reply page sizes \(sizes), unique \(replies.count), expected \(post.subpostCount)")
        XCTAssertNil(next)
        XCTAssertGreaterThan(sizes.count, 1)
        XCTAssertGreaterThanOrEqual(replies.count, post.subpostCount)

        // Validate the selected floor and its replies on disk without fetching
        // the entire public thread or touching the app's saved library.
        let main = try XCTUnwrap(ThreadPageMainPostPolicy.mainPost(in: page))
        let sample = SavedThreadSnapshot(
            thread: page.thread, forum: page.forum,
            posts: [SavedThreadPost(post: main, subposts: []), SavedThreadPost(post: post, subposts: replies)],
            savedAt: Date()
        )
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try SavedThreadStore(baseDirectoryURL: directory).save(sample)
        let reopened = try XCTUnwrap(SavedThreadStore(baseDirectoryURL: directory).entries.first)
        let saved = try XCTUnwrap(reopened.posts.first { $0.id == postID })
        XCTAssertEqual(saved.subposts.map(\.id), replies.map(\.id))
        print("Reopened \(saved.subposts.count) children, \(saved.subposts.filter { $0.floor == 0 }.count) unnumbered")
    }

    func testAnonymousDescendingRepliesStartFromLatestPage() async throws {
        guard ProcessInfo.processInfo.environment["RUN_ANONYMOUS_LIVE_SMOKE"] == "1" else {
            throw XCTSkip("发布前按需运行；日常与 CI 测试不访问贴吧线上服务。")
        }

        let session = SecureRemoteURLSession.make(
            configuration: Self.sessionConfiguration(),
            redirectScope: .baiduHTTPS
        )
        defer { session.invalidateAndCancel() }
        let api = await TiebaAPI(client: TiebaHTTPClient(session: session))
        // Reply counts include nested replies. A busy thread on the first
        // forum page may still have only a single page of top-level posts.
        // Use the known, multi-page public regression sample instead.
        let threadID: Int64 = 9_734_562_888
        let ascending = try await api.threadPage(
            account: nil,
            threadID: threadID,
            page: 1,
            forumID: nil,
            postID: nil,
            seeLz: false,
            sortType: .ascending
        )
        XCTAssertGreaterThan(ascending.totalPage, 1)
        let latestServerPage = ThreadDescendingPaginationPolicy.serverPage(
            logicalPage: 1,
            totalPage: ascending.totalPage
        )
        let latest = try await api.threadPage(
            account: nil,
            threadID: threadID,
            page: latestServerPage,
            forumID: ascending.forum.id,
            postID: nil,
            seeLz: false,
            sortType: .ascending
        )
        let descending = ThreadDescendingPaginationPolicy.normalized(
            latest,
            logicalPage: 1
        )
        let ascendingFloors = ascending.posts.map(\.floor).filter { $0 > 1 }
        let descendingFloors = descending.posts.map(\.floor).filter { $0 > 1 }

        XCTAssertFalse(ascendingFloors.isEmpty)
        XCTAssertFalse(descendingFloors.isEmpty)
        XCTAssertGreaterThan(
            descendingFloors.max() ?? 0,
            ascendingFloors.max() ?? 0,
            "倒序第一页必须从最新楼层开始，而不是只反转正序第一页"
        )
    }

    func testAnonymousHomeForumSearchThreadAndMediaJourney() async throws {
        guard ProcessInfo.processInfo.environment["RUN_ANONYMOUS_LIVE_SMOKE"] == "1" else {
            throw XCTSkip("发布前按需运行；日常与 CI 测试不访问贴吧线上服务。")
        }

        let apiSession = SecureRemoteURLSession.make(
            configuration: Self.sessionConfiguration(),
            redirectScope: .baiduHTTPS
        )
        let mediaSession = SecureRemoteURLSession.make(
            configuration: Self.sessionConfiguration(),
            redirectScope: .publicHTTPS
        )
        defer {
            apiSession.invalidateAndCancel()
            mediaSession.invalidateAndCancel()
        }

        let api = await TiebaAPI(client: TiebaHTTPClient(session: apiSession))

        let home = try await api.personalizedThreads(account: nil, page: 1, loadType: 1)
        XCTAssertFalse(home.isEmpty, "匿名首页应返回至少一个帖子")

        let forumThreads = try await api.forumThreads(
            account: nil,
            forumName: "iphone",
            page: 1,
            category: .replyTime
        )
        XCTAssertFalse(forumThreads.isEmpty, "匿名进吧应返回帖子")

        var mediaResult: SearchResult?
        for page in 1...3 where mediaResult == nil {
            let results = try await api.searchThreads(
                keyword: "iPhone 壁纸",
                page: page,
                sortType: 5,
                filterType: 2,
                forumName: nil,
                pageSize: 30
            )
            mediaResult = results.results.first(where: { result in
                result.blocks.contains(where: \ContentBlock.isMedia)
            })
            if results.hasMore == false { break }
        }

        let result = try XCTUnwrap(mediaResult, "匿名搜索前三页应至少包含一个媒体帖子")
        let detail = try await api.threadPage(
            account: nil,
            threadID: result.threadID,
            page: 1,
            forumID: result.forumID,
            postID: result.postID,
            seeLz: false,
            sortType: .ascending
        )
        XCTAssertEqual(detail.thread.id, result.threadID)

        let detailBlocks = detail.thread.blocks
            + (detail.mainPost?.blocks ?? [])
            + detail.posts.flatMap(\.blocks)
        let mediaBlocks = detailBlocks.filter(\ContentBlock.isMedia)
        let candidateBlocks = mediaBlocks.isEmpty ? result.blocks.filter(\ContentBlock.isMedia) : mediaBlocks
        XCTAssertFalse(candidateBlocks.isEmpty, "帖子详情或命中结果应保留媒体映射")

        if let imageURL = candidateBlocks.compactMap(\.safeImageURL).first {
            var request = URLRequest(url: imageURL)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, response) = try await BoundedURLSession(session: mediaSession).data(
                for: request,
                maximumBytes: 30 * 1_024 * 1_024,
                requiredMIMEPrefix: "image/"
            )
            XCTAssertFalse(data.isEmpty)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        } else {
            let videoURL = try XCTUnwrap(candidateBlocks.compactMap(\.safeVideoURL).first)
            XCTAssertEqual(videoURL.scheme, "https")
        }
    }

    private static func sessionConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 45
        return configuration
    }
}

private extension ContentBlock {
    var isMedia: Bool {
        switch self {
        case .image, .video:
            return true
        default:
            return false
        }
    }

    var safeImageURL: URL? {
        guard case let .image(image) = self else { return nil }
        return [image.originalURL, image.thumbnailURL]
            .compactMap { $0 }
            .compactMap { TiebaURL.image($0.absoluteString) }
            .first
    }

    var safeVideoURL: URL? {
        guard case let .video(video) = self else { return nil }
        return [video.videoURL, video.webURL]
            .compactMap { $0 }
            .compactMap { TiebaURL.video($0.absoluteString) }
            .first
    }
}
