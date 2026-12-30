import Foundation
import SwiftUI

/// A system sheet may be re-created when columns collapse or the display
/// changes. Keep unsent work and its draft permissions on this route only.
@MainActor
final class ContentComposerRoute: ObservableObject, Identifiable, Equatable {
    nonisolated let id = UUID()
    let target: ContentSubmissionTarget
    let editor = ContentComposerEditor()
    @Published var draftLoadState: ContentComposerDraftLoadState = .loading
    var draft: ContentDraft?
#if DEBUG
    var fixtureDraftLoadAttempts = 0
#endif

    init(target: ContentSubmissionTarget) {
        self.target = target
    }

    nonisolated static func == (lhs: ContentComposerRoute, rhs: ContentComposerRoute) -> Bool {
        lhs === rhs
    }

    /// A sheet can finish a read after a replacement sheet is already
    /// editable. Ignore that result even when it reports a damaged draft.
    @discardableResult
    func finishDraftLoad(_ outcome: ContentDraftLoadOutcome) -> Bool {
        guard draftLoadState == .loading else { return false }
        switch outcome {
        case let .loaded(loadedDraft):
            draft = loadedDraft
            editor.restore(loadedDraft, kind: target.kind)
            draftLoadState = .loaded
            return true
        case let .damaged(damage):
            draftLoadState = .damaged(damage)
        case .unavailable:
            draftLoadState = .unavailable
        }
        return false
    }
}

enum ContentSubmissionRiskPolicy {
    static let acknowledgementKey = "TiebaPure.contentSubmissionRiskAcknowledged.v2"

    static func hasAcknowledged(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: acknowledgementKey)
    }

    static func acknowledge(defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: acknowledgementKey)
    }

    static func reset(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: acknowledgementKey)
    }
}

private enum ContentComposerPresentationError: LocalizedError {
    case draftPersistenceUnavailable

    var errorDescription: String? {
        "草稿暂时无法保存，请保留当前页面后重试。"
    }
}

enum ContentComposerDraftLoadState: Equatable {
    case loading
    case loaded
    case temporary
    case unavailable
    case damaged(ContentDraftDamage)
    case deletingDamaged(ContentDraftDamage)
    case damagedDeleteFailed(ContentDraftDamage)

    var allowsDraftChanges: Bool { self == .loaded }

    /// Temporary editing must leave even an unreadable draft untouched.
    func cleanUpAfterSending(_ delete: () -> Bool) -> Bool {
        !allowsDraftChanges || delete()
    }

    static func afterDamagedDraftDeletion(
        damage: ContentDraftDamage,
        succeeded: Bool
    ) -> ContentComposerDraftLoadState {
        succeeded ? .loaded : .damagedDeleteFailed(damage)
    }
}

private extension ContentDraftDamage {
    var userFacingMessage: String {
        switch self {
        case .targetMetadata:
            return "本机草稿的发布位置数据无法恢复。为避免发到错误位置，编辑器不会打开这份草稿。"
        case .attachmentContainer:
            return "本机草稿的图片数据无法恢复。为避免覆盖现有内容，编辑器不会打开这份草稿。"
        }
    }

    var accessibilityDescription: String {
        switch self {
        case .targetMetadata:
            return "发布位置数据损坏"
        case .attachmentContainer:
            return "图片数据损坏"
        }
    }
}

struct ContentComposerPresentation: View {
    @EnvironmentObject private var environment: AppEnvironment
    @Environment(\.dismiss) private var dismiss

    let account: Account
    @ObservedObject var route: ContentComposerRoute
    // SwiftUI writes the alert binding while dismissing it. Keep visibility
    // in the sheet, and recheck consent if a fold recreates that sheet.
    @State private var showsRiskConfirmation = false
    @State private var showsDamagedDraftDeletionConfirmation = false
    private var target: ContentSubmissionTarget { route.target }
    let onDismiss: () -> Void
    var onSent: (ContentSubmissionReceipt) -> Void = { _ in }
    var onDraftCleanupFailure: () -> Void = {}

    private var saveDraftAction: ContentComposerView.SaveDraftAction? {
        guard route.draftLoadState.allowsDraftChanges else { return nil }
        return saveDraft
    }

    var body: some View {
        Group {
            switch route.draftLoadState {
            case .loaded, .temporary:
                ContentComposerView(
                    target: target,
                    editor: route.editor,
                    onCancel: close,
                    onSaveDraft: saveDraftAction,
                    onSend: submit,
                    onSent: finish
                )
            case .loading:
                draftStateNavigation {
                    ReaderStateView.loading("正在恢复草稿")
                        .accessibilityIdentifier("content-composer-loading")
                }
            case .unavailable:
                draftStateNavigation {
                    ScrollView {
                        ReaderStateView.error(
                            title: "无法恢复草稿",
                            message: "本机草稿读取失败。可以重试，或临时编辑并保留原草稿。",
                            actionTitle: "重试",
                            action: retryDraftLoad
                        )
                        .accessibilityIdentifier("content-composer-draft-load-error")
                        temporaryEditingButton
                    }
                }
            case let .damaged(damage):
                damagedDraftNavigation(
                    damage: damage,
                    deletionFailed: false
                )
            case let .deletingDamaged(damage):
                draftStateNavigation {
                    ReaderStateView.loading("正在删除损坏草稿")
                        .accessibilityIdentifier("content-composer-draft-deleting")
                        .accessibilityValue(damage.accessibilityDescription)
                }
            case let .damagedDeleteFailed(damage):
                damagedDraftNavigation(
                    damage: damage,
                    deletionFailed: true
                )
            }
        }
        .task(id: route.draftLoadState) {
            switch route.draftLoadState {
            case .loading:
                await loadDraft()
            case .loaded, .temporary:
                showsRiskConfirmation = !ContentSubmissionRiskPolicy.hasAcknowledged()
            case .unavailable, .damaged, .deletingDamaged, .damagedDeleteFailed:
                break
            }
        }
        .alert("实验性发布功能", isPresented: $showsRiskConfirmation) {
            Button("取消", role: .cancel) {
                close()
            }
            Button("了解并继续") {
                ContentSubmissionRiskPolicy.acknowledge()
            }
        } message: {
            Text("TiebaPure 通过非官方实验接口发帖和回复。使用时可能触发贴吧风控，导致内容被隐藏或删除、发帖或回帖等账号功能受限；极端情况下账号可能被冻结。若发送结果无法确认，应用不会自动重发，请先刷新页面核对。")
        }
        .confirmationDialog(
            "删除损坏草稿？",
            isPresented: $showsDamagedDraftDeletionConfirmation,
            titleVisibility: .visible
        ) {
            Button("删除草稿并继续", role: .destructive) {
                deleteDamagedDraft()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("损坏草稿无法恢复。删除后将打开空编辑器，此操作无法撤销。")
        }
    }

    private func draftStateNavigation<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        NavigationStack {
            content()
                .background(Color(uiColor: .systemGroupedBackground))
                .navigationTitle("发布内容")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消", action: close)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                }
        }
    }

    private var temporaryEditingButton: some View {
        Button("临时编辑，不保存草稿") {
            route.draft = nil
            route.draftLoadState = .temporary
        }
        .accessibilityIdentifier("content-composer-temporary-edit")
        .minTouchTarget()
    }

    private func damagedDraftNavigation(
        damage: ContentDraftDamage,
        deletionFailed: Bool
    ) -> some View {
        draftStateNavigation {
            ScrollView {
                damagedDraftNotice(damage: damage, deletionFailed: deletionFailed)
                temporaryEditingButton
            }
        }
    }

    private func damagedDraftNotice(damage: ContentDraftDamage, deletionFailed: Bool) -> some View {
        ReaderStateView.error(
            title: deletionFailed ? "删除草稿失败" : "草稿已损坏",
            message: deletionFailed
                ? "损坏草稿仍保留在本机，编辑器不会覆盖它。请重试删除或稍后再试。"
                : damage.userFacingMessage,
            actionTitle: deletionFailed ? "重试删除" : "删除草稿并继续",
            action: {
                showsDamagedDraftDeletionConfirmation = true
            }
        )
        .accessibilityIdentifier(
            deletionFailed
                ? "content-composer-draft-delete-failed"
                : "content-composer-draft-damaged"
        )
    }

    @MainActor
    private func loadDraft() async {
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("UITEST_FAIL_CONTENT_DRAFT_LOAD_ONCE"),
           route.fixtureDraftLoadAttempts == 0 {
            route.fixtureDraftLoadAttempts += 1
            route.finishDraftLoad(.unavailable)
            return
        }
#endif
        let outcome = await environment.contentDraftStore.loadAsync(
            accountID: account.id,
            target: target
        )
        guard !Task.isCancelled else { return }
        route.finishDraftLoad(outcome)
    }

    private func retryDraftLoad() {
        guard route.draftLoadState == .unavailable else { return }
        environment.contentDraftStore.retryOpeningIfUnavailable()
        route.draftLoadState = .loading
    }

    private func deleteDamagedDraft() {
        let damage: ContentDraftDamage
        switch route.draftLoadState {
        case let .damaged(currentDamage), let .damagedDeleteFailed(currentDamage):
            damage = currentDamage
        default:
            return
        }

        route.draftLoadState = .deletingDamaged(damage)
        Task { @MainActor in
            let didDelete = environment.contentDraftStore.delete(
                accountID: account.id,
                target: target
            )
            guard Task.isCancelled == false else { return }
            route.draft = nil
            route.draftLoadState = .afterDamagedDraftDeletion(
                damage: damage,
                succeeded: didDelete
            )
        }
    }

    private func saveDraft(_ request: ContentSubmissionRequest) async throws {
        guard route.draftLoadState.allowsDraftChanges else {
            throw ContentComposerPresentationError.draftPersistenceUnavailable
        }
        let updatedAt = Date()
        do {
            try await environment.contentDraftStore.saveAsync(
                accountID: account.id,
                target: request.target,
                title: request.title,
                body: request.body,
                images: request.images,
                updatedAt: updatedAt
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ContentComposerPresentationError.draftPersistenceUnavailable
        }
        route.draft = ContentDraft(
            accountID: account.id,
            target: request.target,
            title: request.title,
            body: request.body,
            images: request.images,
            updatedAt: updatedAt
        )
    }

    private func submit(_ request: ContentSubmissionRequest) async throws -> ContentSubmissionReceipt {
        try await environment.contentSubmissionCoordinator.submit(
            account: account,
            request: request
        )
    }

    private func finish(_ receipt: ContentSubmissionReceipt) {
        let didDeleteDraft = route.draftLoadState.cleanUpAfterSending {
            environment.contentDraftStore.deleteAfterSending(route.draft)
        }
        route.draft = nil
        onSent(receipt)
        DispatchQueue.main.async {
            close()
        }
        if didDeleteDraft == false {
            onDraftCleanupFailure()
        }
    }

    private func close() {
        dismiss()
        onDismiss()
    }
}

struct ContentReplyEntryBar: View {
    let title: String
    let accessibilityIdentifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: TiebaPureTheme.Spacing.sm) {
                Image(systemName: "square.and.pencil")
                    .foregroundStyle(TiebaPureTheme.ColorToken.primaryAccent)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, TiebaPureTheme.Spacing.md)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(Color(uiColor: .secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, TiebaPureTheme.Spacing.md)
        .padding(.vertical, TiebaPureTheme.Spacing.xs)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .accessibilityLabel(title)
        .accessibilityHint("打开回复编辑器")
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}
