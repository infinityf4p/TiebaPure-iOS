import SwiftUI

struct MyRepliesView: View {
    @EnvironmentObject private var environment: AppEnvironment
    let account: Account
    @ObservedObject var deletions: OwnReplyDeletionLedger
    let openThreadInParent: (ReaderSplitThreadRoute) -> Void

    @State private var replies: [OwnReply] = []
    @State private var nextPage = 1
    @State private var hasMore = true
    @State private var visibility: UserContentVisibility = .visible
    @State private var isLoading = false
    @State private var didLoad = false
    @State private var loadFailure: LoadFailure?
    @State private var pendingDeletion: OwnReply?
    @State private var deletionFailure: UserProfileMutationPresentationPolicy.Failure?

    private struct LoadFailure {
        let message: String
        let replacing: Bool
    }

    var body: some View {
        VStack(spacing: 0) {
            let visible = replies.filter { status($0) != .deleted }
            if isLoading, visible.isEmpty {
                ReaderStateView.loading("正在加载你的回帖")
            } else if let loadFailure, visible.isEmpty {
                ReaderStateView.error(message: loadFailure.message) {
                    Task { await load(replacing: loadFailure.replacing) }
                }
            } else if visibility == .privateContent {
                ReaderStateView.empty(
                    title: "暂时无法查看回帖",
                    message: "当前账号的回帖列表不可见。",
                    actionTitle: "重试",
                    action: { Task { await load(replacing: true) } }
                )
                .accessibilityIdentifier("my-replies-private")
            } else if visible.isEmpty {
                ReaderStateView.empty(
                    title: hasMore ? "本页没有可显示的回帖" : "还没有回帖",
                    message: "你发过的回复会显示在这里。",
                    actionTitle: hasMore ? "继续加载" : "刷新",
                    action: { Task { await load(replacing: !hasMore) } }
                )
                .accessibilityIdentifier("my-replies-empty")
            } else {
                replyList(visible)
            }
        }
        .navigationTitle("我的回帖")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard !didLoad else { return }
            await load(replacing: true)
        }
        .confirmationDialog(
            "删除这条回复？",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if $0 == false { pendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let reply = pendingDeletion {
                Button("删除回复", role: .destructive) {
                    Task { await delete(reply) }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            if let reply = pendingDeletion {
                Text("将删除你在「\(reply.forumName)」的这条回复。\n\(replyPreview(reply))")
            }
        }
        .alert(
            deletionFailure == .resultPending ? "删除结果待确认" : "删除失败",
            isPresented: Binding(
                get: { deletionFailure != nil },
                set: { if !$0 { deletionFailure = nil } }
            ),
            presenting: deletionFailure
        ) { failure in
            if failure == .resultPending {
                Button("刷新核对") { Task { await load(replacing: true) } }
            }
            Button("好", role: .cancel) {}
        } message: { failure in
            switch failure {
            case .resultPending:
                Text("请求已发出，贴吧没有返回明确结果。请先刷新列表核对，避免重复删除。")
            case .retryable(let message):
                Text(message)
            }
        }
    }

    private func replyList(_ visible: [OwnReply]) -> some View {
        List {
            Section {
                ForEach(visible) { reply in
                    replyRow(reply)
                }
            } footer: {
                Text("轻点回复查看原帖，左滑或轻点垃圾桶可删除这条回复。")
            }
            if let loadFailure {
                Section {
                    InlineLoadErrorView(message: loadFailure.message) {
                        Task { await load(replacing: loadFailure.replacing) }
                    }
                }
            } else if hasMore {
                Section {
                    Button {
                        Task { await load(replacing: false) }
                    } label: {
                        if isLoading {
                            ProgressView().frame(maxWidth: .infinity)
                        } else {
                            Text("加载更多").frame(maxWidth: .infinity)
                        }
                    }
                    .disabled(isLoading)
                    .accessibilityIdentifier("my-replies-load-more")
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await load(replacing: true) }
    }

    private func status(_ reply: OwnReply) -> OwnReplyDeletionLedger.Status? {
        deletions.status(accountID: account.id, replyID: reply.id)
    }

    private func replyRow(_ reply: OwnReply) -> some View {
        let state = status(reply)
        let canDelete = state == nil && reply.forumID > 0
            && !reply.forumName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: TiebaPureTheme.Spacing.sm) {
            Button {
                openThreadInParent(ReaderSplitThreadRoute(
                    threadID: reply.threadID,
                    forumID: reply.forumID > 0 ? reply.forumID : nil,
                    initialPostID: reply.isSubpost ? nil : reply.id,
                    initialSubpostID: reply.isSubpost ? reply.id : nil
                ))
            } label: {
                row(reply)
            }
            .buttonStyle(.plain)
            .disabled(state == .deleting)
            .accessibilityIdentifier("my-reply-\(reply.id)")

            if state == .deleting {
                ProgressView().frame(width: 44, height: 44)
                    .accessibilityLabel("正在删除回复")
            } else if case .needsRefresh = state {
                Button {
                    Task { await load(replacing: true) }
                } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 44, height: 44)
                }
                .buttonStyle(.borderless)
                .disabled(isLoading)
                .accessibilityLabel("删除结果待确认，刷新核对")
                .accessibilityIdentifier("my-reply-check-\(reply.id)")
            } else if canDelete {
                Button {
                    pendingDeletion = reply
                } label: {
                    Image(systemName: "trash").frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.red)
                .accessibilityLabel("删除这条回复")
                .accessibilityIdentifier("my-reply-delete-\(reply.id)")
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if canDelete {
                Button("删除", role: .destructive) { pendingDeletion = reply }
            }
        }
    }

    private func row(_ reply: OwnReply) -> some View {
        VStack(alignment: .leading, spacing: TiebaPureTheme.Spacing.xxs) {
            HStack(spacing: TiebaPureTheme.Spacing.xs) {
                if reply.forumName.isEmpty == false {
                    Text(reply.forumName)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(TiebaPureTheme.ColorToken.primaryAccent)
                        .lineLimit(1)
                }

                Spacer(minLength: TiebaPureTheme.Spacing.xs)

                if let createdAt = reply.createdAt {
                    Text(ReaderDateText.string(from: createdAt))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if reply.threadTitle.isEmpty == false {
                Text(reply.threadTitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(reply.body.isEmpty ? "（无文字内容）" : reply.body)
                .font(.body)
                .foregroundStyle(.primary)
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, TiebaPureTheme.Spacing.xxs)
        .contentShape(Rectangle())
    }

    private func replyPreview(_ reply: OwnReply) -> String {
        let text = reply.body.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "（无文字内容）" : String(text.prefix(60))
    }

    private func load(replacing: Bool) async {
        guard !isLoading, replacing || hasMore else { return }
        isLoading = true
        loadFailure = nil
        defer { isLoading = false }
        var replace = replacing
        var hiddenPageCount = 0
        do {
            while true {
                let requestedPage = replace ? 1 : nextPage
                let checks = deletions.pendingChecks(accountID: account.id)
                let page = try await environment.api.ownReplies(account: account, page: requestedPage)
                try Task.checkCancellation()
                let rows = deletions.visibleReplies(page.replies, accountID: account.id, checking: checks)
                let inserted = replies.mergePage(rows, replacing: replace)
                visibility = page.visibility
                let following = TiebaPaginationPolicy.nextPage(
                    requestedPage: requestedPage, responseCurrentPage: page.currentPage
                )
                if let following { nextPage = following }
                hasMore = page.visibility == .visible && page.hasMore && following != nil
                didLoad = true
                let decision = LocallyFilteredPaginationPolicy.decision(
                    visibleItemCount: inserted.count,
                    serverHasMore: hasMore,
                    consecutiveHiddenPageCount: hiddenPageCount
                )
                guard decision.shouldAutomaticallyLoadNextPage else { return }
                replace = false
                hiddenPageCount = decision.consecutiveHiddenPageCount
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            didLoad = true
            loadFailure = LoadFailure(message: ReaderErrorMessage.message(for: error), replacing: replace)
        }
    }

    private func delete(_ reply: OwnReply) async {
        pendingDeletion = nil
        guard replies.contains(reply), status(reply) == nil else { return }
        do {
            try await environment.deleteOwnReply(reply, account: account)
            replies.removeAll { $0.id == reply.id }
        } catch is CancellationError {
            return
        } catch {
            deletionFailure = UserProfileMutationPresentationPolicy.failure(for: error)
        }
    }
}
