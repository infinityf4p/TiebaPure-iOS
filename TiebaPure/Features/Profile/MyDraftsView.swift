import SwiftUI

struct MyDraftsView: View {
    @EnvironmentObject private var environment: AppEnvironment

    let account: Account
    let openThreadInParent: (ReaderSplitThreadRoute) -> Void
    let openForumInParent: (Forum) -> Void

    @State private var drafts: [ContentDraftSummary] = []
    @State private var isLoading = false
    @State private var loadGeneration = 0
    @State private var errorMessage: String?
    @State private var pendingDeletion: ContentDraftSummary?
    @State private var actionError: String?

    var body: some View {
        Group {
            if isLoading, drafts.isEmpty {
                ReaderStateView.loading("正在读取本机草稿")
                    .frame(minHeight: 220)
                    .background(Color(uiColor: .systemBackground))
            } else if let errorMessage, drafts.isEmpty {
                ReaderStateView.error(message: errorMessage) {
                    Task { await load() }
                }
                .frame(minHeight: 220)
                .background(Color(uiColor: .systemBackground))
            } else if drafts.isEmpty {
                ReaderStateView.empty(
                    title: "本机没有草稿",
                    message: "编辑器里「保存草稿」保存的内容会出现在这里。"
                )
                .frame(minHeight: 220)
                .background(Color(uiColor: .systemBackground))
                .accessibilityIdentifier("my-drafts-empty")
            } else {
                List {
                    Section {
                        ForEach(drafts) { draft in
                            HStack(spacing: TiebaPureTheme.Spacing.sm) {
                                Button {
                                    open(draft)
                                } label: {
                                    row(draft)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("my-draft-\(draft.target.draftKey)")

                                Button {
                                    pendingDeletion = draft
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.body)
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.red)
                                .accessibilityLabel("删除这份草稿")
                                .accessibilityIdentifier("my-draft-delete-\(draft.target.draftKey)")
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button("删除", role: .destructive) {
                                    pendingDeletion = draft
                                }
                            }
                        }
                    } footer: {
                        Text("轻点垃圾桶或左滑可以删除草稿。删除只影响本机保存的这份草稿。")
                    }
                }
                .listStyle(.insetGrouped)
                .refreshable { await load() }
            }
        }
        .navigationTitle("我的草稿")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: account.sessionIdentity) { await load() }
        .confirmationDialog(
            "删除这份草稿？",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if $0 == false { pendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let draft = pendingDeletion {
                Button("删除草稿", role: .destructive) {
                    delete(draft)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            if let draft = pendingDeletion {
                Text("将删除「\(draft.prompt)」的本机草稿。\n\(preview(draft))")
            }
        }
        .alert(
            "操作失败",
            isPresented: Binding(
                get: { actionError != nil },
                set: { if $0 == false { actionError = nil } }
            )
        ) {
            Button("好", role: .cancel) {}
        } message: {
            Text(actionError ?? "")
        }
    }

    private func row(_ draft: ContentDraftSummary) -> some View {
        VStack(alignment: .leading, spacing: TiebaPureTheme.Spacing.xxs) {
            HStack(spacing: TiebaPureTheme.Spacing.xs) {
                Text(draft.prompt)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(TiebaPureTheme.ColorToken.primaryAccent)
                    .lineLimit(2)

                Spacer(minLength: TiebaPureTheme.Spacing.xs)

                Text(ReaderDateText.string(from: draft.updatedAt))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
                Text(draft.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(preview(draft))
                .font(.body)
                .foregroundStyle(.primary)
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)

            if draft.hasAttachments {
                Text("含图片附件（\(byteCountText(draft.attachmentPayloadByteCount))）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, TiebaPureTheme.Spacing.xxs)
        .contentShape(Rectangle())
    }

    private func preview(_ draft: ContentDraftSummary) -> String {
        let text = draft.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.isEmpty == false else { return "（无文字内容）" }
        return String(text.prefix(80))
    }

    private func byteCountText(_ bytes: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(bytes))
    }

    /// Opens what the draft is about: the thread it replies to, or the forum it
    /// would post in. The editor itself is only opened from the entry point the
    /// draft belongs to, which knows the reply context.
    private func open(_ draft: ContentDraftSummary) {
        let target = draft.target
        if let threadID = target.threadID, threadID > 0 {
            openThreadInParent(
                ReaderSplitThreadRoute(
                    threadID: threadID,
                    forumID: target.forumID > 0 ? target.forumID : nil
                )
            )
        } else if target.forumID > 0 {
            openForumInParent(
                Forum(
                    id: target.forumID,
                    name: target.forumName,
                    displayName: target.forumDisplayName,
                    avatarURL: nil,
                    memberCount: 0,
                    threadCount: 0
                )
            )
        }
    }

    private func load() async {
        loadGeneration &+= 1
        let generation = loadGeneration
        isLoading = true
        errorMessage = nil
        defer { if generation == loadGeneration { isLoading = false } }
        do {
            let rows = try await environment.contentDraftStore.summaries(accountID: account.id)
            guard !Task.isCancelled, generation == loadGeneration else { return }
            drafts = rows
        } catch is CancellationError {
            return
        } catch {
            guard generation == loadGeneration else { return }
            errorMessage = ReaderErrorMessage.message(for: error)
            if !drafts.isEmpty { actionError = errorMessage }
        }
    }

    private func delete(_ draft: ContentDraftSummary) {
        pendingDeletion = nil
        guard draft.accountID == account.id else { return }
        loadGeneration &+= 1
        isLoading = false
        switch environment.contentDraftStore.delete(draft) {
        case .removed:
            drafts.removeAll { $0.id == draft.id }
        case .changed:
            actionError = "草稿已更新，未删除。请查看最新内容后再确认。"
            Task { await load() }
        case .failed:
            actionError = "本机草稿删除失败，草稿仍然保留。"
        }
    }
}
