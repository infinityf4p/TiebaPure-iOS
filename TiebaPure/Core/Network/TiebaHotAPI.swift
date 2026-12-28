import Foundation

enum TiebaHotRequestFactory {
    /// One listing per sub-tab: the tab id stays fixed and the code is the only
    /// variable part. The tab list itself comes back on every response, so the
    /// first request needs no discovery round.
    ///
    /// An empty code folds into `HotTab.allCode`, so no caller can send a
    /// code-less request: it and "all" answer with the same 4-thread default,
    /// which the API layer turns into the merged 全部 listing.
    static func request(
        account: Account?,
        tabCode: String,
        requestBuilder: TiebaRequestBuilder
    ) -> Tieba_HotThreadList_HotThreadListRequest {
        var requestData = Tieba_HotThreadList_HotThreadListRequestData()
        requestData.common = requestBuilder.common(account: account)
        requestData.tabID = "1"
        requestData.tabCode = tabCode.isEmpty ? HotTab.allCode : tabCode

        var request = Tieba_HotThreadList_HotThreadListRequest()
        request.data = requestData
        return request
    }
}

enum HotFeedMapper {
    static func makeFeed(
        from data: Tieba_HotThreadList_HotThreadListResponseData
    ) -> HotFeed {
        var seenCodes = Set<String>()
        var tabs = data.hotThreadTabInfo.compactMap { tab -> HotTab? in
            let code = tab.tabCode.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = tab.tabName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !code.isEmpty, !name.isEmpty, seenCodes.insert(code).inserted else { return nil }
            return HotTab(code: code, name: name)
        }
        // The service lists only its category sub-tabs, so without this chip
        // the bar would have no way back to the whole list after a category is
        // picked. A category already called "all" would then duplicate it.
        if !seenCodes.contains(HotTab.allCode) {
            tabs.insert(HotTab.all, at: 0)
        }
        return HotFeed(
            tabs: tabs,
            topics: topics(in: data),
            threads: dedupedByID(
                data.threadInfo
                    .filter(TiebaContentFilter.shouldMap(thread:))
                    .map { ThreadMapper.fromThreadInfo($0, usersByID: [:]) }
            )
        )
    }

    /// 话题榜 rows. A topic without an id or a name has nothing to render and
    /// nothing to identify it by.
    private static func topics(
        in data: Tieba_HotThreadList_HotThreadListResponseData
    ) -> [HotTopic] {
        var seenIDs = Set<Int64>()
        return data.topicList.compactMap { topic -> HotTopic? in
            let name = topic.topicName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let id = Int64(exactly: topic.topicID), id > 0,
                  !name.isEmpty, seenIDs.insert(id).inserted else { return nil }
            return HotTopic(
                id: id,
                name: name,
                discussCount: Int(clamping: topic.discussNum)
            )
        }
    }

    /// The same thread can appear twice in one listing (a pinned row repeated at
    /// the top of a sub-tab), and duplicate row identities break list diffing.
    private static func dedupedByID(_ threads: [ThreadSummary]) -> [ThreadSummary] {
        var seen = Set<Int64>()
        return threads.filter { seen.insert($0.id).inserted }
    }
}

extension TiebaAPI {
    /// 热点 (hot threads) for one sub-tab of the home hot-thread tab.
    ///
    /// The service has no whole-list code, so `HotTab.allCode` is assembled from
    /// the category listings instead of being one request; every other code is
    /// exactly one. Threads are filtered and mapped exactly like the
    /// personalized feed so both tabs share one row presentation.
    func hotThreads(account: Account?, tabCode: String) async throws -> HotFeed {
        guard tabCode.isEmpty || tabCode == HotTab.allCode else {
            return try await hotThreadsListing(account: account, tabCode: tabCode)
        }
        return try await allHotThreads(account: account)
    }

    /// 全部: the service's default listing (its rows, the tab list and the
    /// 话题榜) plus every category listing merged into one 热度-ordered list.
    private func allHotThreads(account: Account?) async throws -> HotFeed {
        let base = try await hotThreadsListing(account: account, tabCode: HotTab.allCode)
        let categoryCodes = base.tabs.map(\.code).filter { $0 != HotTab.allCode }
        guard categoryCodes.isEmpty == false else { return base }

        let feeds = await HotFeedMerge.loadCategories(categoryCodes) { code in
            do {
                return try await hotThreadsListing(account: account, tabCode: code)
            } catch is CancellationError {
                return nil
            } catch {
                if Task.isCancelled || (error as? URLError)?.code == .cancelled { return nil }
                await AppLog.shared.recordError(
                    "首页热点",
                    "分类拉取失败，本次只用其余分类",
                    error: error
                )
                return nil
            }
        }
        // A superseded load (another tab was tapped) must not report itself as a
        // successful, smaller 全部 merge.
        try Task.checkCancellation()

        let merged = HotFeedMerge.threads(from: [base] + feeds)
        await AppLog.shared.record(
            .info,
            "首页热点",
            "全部合并 \(categoryCodes.count) 个分类：默认 \(base.threads.count) 条 + 分类 "
                + "\(feeds.reduce(0) { $0 + $1.threads.count }) 条 → 去重后 \(merged.count) 条 "
                + "话题\(base.topics.count)条"
        )
        return HotFeed(tabs: base.tabs, topics: base.topics, threads: merged)
    }

    /// One listing from one request, with the diagnostic line that separates
    /// "the service sent four threads" from "we filtered them".
    private func hotThreadsListing(account: Account?, tabCode: String) async throws -> HotFeed {
        let request = TiebaHotRequestFactory.request(
            account: account,
            tabCode: tabCode,
            requestBuilder: requestBuilder
        )
        let multipart = try requestBuilder.multipart(
            protobuf: request,
            account: account,
            includeSToken: false
        )
        do {
            let response = try await client.postProtobuf(
                .hotThreadList,
                body: multipart.body,
                contentType: multipart.contentType,
                headers: [
                    "X-BD-DATA-TYPE": "protobuf",
                    "Cookie": TiebaFeedCookie.value(for: account)
                ],
                as: Tieba_HotThreadList_HotThreadListResponse.self
            )

            try validateTiebaError(response.error)
            guard response.hasData else { throw TiebaAPIError.emptyResponse }
            let feed = HotFeedMapper.makeFeed(from: response.data)
            await AppLog.shared.record(
                .info,
                "首页热点",
                "展示分类\(feed.tabs.count)个 原始\(response.data.threadInfo.count)条 保留\(feed.threads.count)条"
            )
            return feed
        } catch {
            // Switching tabs cancels the in-flight read; that is not a failure
            // and should not fill the log with errors.
            if error is CancellationError || (error as? URLError)?.code == .cancelled || Task.isCancelled {
                throw error
            }
            await AppLog.shared.recordError(
                "首页热点",
                "热点加载失败",
                error: error
            )
            throw error
        }
    }
}
