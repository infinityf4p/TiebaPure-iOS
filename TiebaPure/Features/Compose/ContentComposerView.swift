import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Separate from the sheet's presentation so typing never rebuilds its host.
/// Each route gets a fresh editor, including temporary and recovered drafts.
@MainActor
final class ContentComposerEditor: ObservableObject {
    // A sheet can be re-created more than once during a single resize.
    // Preserve the last user focus across those transient presentations.
    fileprivate var editingField: ContentComposerField?
    @Published fileprivate var showsEmoticons = false
    private var selections: [ContentComposerField: (text: String, range: Range<String.Index>)] = [:]

    func rememberSelection(_ range: Range<String.Index>, in field: ContentComposerField) {
        let text = field == .title ? title : bodyText
        guard range.lowerBound >= text.startIndex, range.upperBound <= text.endIndex else {
            selections[field] = nil
            return
        }
        selections[field] = (text, range)
    }

    func selection(in field: ContentComposerField) -> Range<String.Index>? {
        // Canonically equal strings can have different byte offsets.
        let text = field == .title ? title : bodyText
        guard let saved = selections[field], saved.text.utf8.elementsEqual(text.utf8) else { return nil }
        return saved.range
    }

    @Published var title = ""
    @Published var bodyText = ""
    @Published var attachments: [ContentSubmissionImage] = []
    @Published fileprivate var savedSnapshot = ContentComposerSnapshot(title: "", body: "", images: [])
    @Published fileprivate var submissionState: ContentComposerSubmissionState = .idle
    @Published fileprivate var isSavingDraft = false
    @Published fileprivate var draftStatusMessage: String?

    @Published private(set) var photoLoadProgress: (completed: Int, total: Int)?
    @Published fileprivate(set) var attachmentErrorMessage: String?
    private var photoLoadingTask: Task<Void, Never>?

    deinit {
        photoLoadingTask?.cancel()
    }

    // The route can outlive a sheet when the window changes size. Hold the
    // import here so a new sheet sees the same progress and cannot start a
    // second batch. A dismissed route must not be kept alive by its loader.
    @discardableResult
    func importPhotos(
        count: Int,
        kind: ContentSubmissionKind,
        load: @escaping @MainActor (Int) async throws -> ContentSubmissionImage
    ) -> Task<Void, Never>? {
        let limit = ContentComposerPolicy.remainingImageSlots(currentCount: attachments.count, kind: kind)
        let total = min(limit, count)
        guard total > 0, photoLoadingTask == nil else { return nil }
        attachmentErrorMessage = nil
        photoLoadProgress = (0, total)
        let task = Task { [weak self] in
            defer {
                self?.photoLoadingTask = nil
                self?.photoLoadProgress = nil
            }
            var prepared: [ContentSubmissionImage] = []
            var firstError: String?
            for index in 0..<total {
                guard !Task.isCancelled else { return }
                do {
                    prepared.append(try await load(index))
                } catch is CancellationError {
                    // The picker may cancel one item without cancelling the batch.
                    if Task.isCancelled { return }
                } catch {
                    firstError = firstError ?? error.localizedDescription
                }
                self?.photoLoadProgress = (index + 1, total)
            }
            guard !Task.isCancelled, let self else { return }
            let available = ContentComposerPolicy.remainingImageSlots(currentCount: attachments.count, kind: kind)
            attachments.append(contentsOf: prepared.prefix(available))
            attachmentErrorMessage = firstError
            if !submissionState.didSucceed {
                submissionState = .idle
            }
        }
        photoLoadingTask = task
        return task
    }

    func restore(_ draft: ContentDraft?, kind: ContentSubmissionKind) {
        editingField = nil
        showsEmoticons = false
        selections.removeAll()
        title = draft?.title ?? ""
        bodyText = draft?.body ?? ""
        attachments = Array((draft?.images ?? []).prefix(ContentComposerPolicy.maximumImages(for: kind)))
        savedSnapshot = ContentComposerSnapshot(title: title, body: bodyText, images: attachments)
    }
}

struct ContentComposerView: View {
    typealias SaveDraftAction = @MainActor (ContentSubmissionRequest) async throws -> Void
    typealias SendAction = @MainActor (ContentSubmissionRequest) async throws -> ContentSubmissionReceipt

    let target: ContentSubmissionTarget

    private let onCancel: () -> Void
    private let onSaveDraft: SaveDraftAction?
    private let onSend: SendAction
    private let onSent: (ContentSubmissionReceipt) -> Void

    @ObservedObject private var editor: ContentComposerEditor
    @State private var photoSelection: [PhotosPickerItem] = []
    @State private var showsUnsavedChangesConfirmation = false
    @StateObject private var dismissalGate = ContentComposerDismissalGate()

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @FocusState private var focusedField: ContentComposerField?
    @ScaledMetric(relativeTo: .body) private var editorMinimumHeight = 180
    // One line each for the reply context, body and attachment headings.
    @ScaledMetric(relativeTo: .body) private var replyLabelHeight: CGFloat = 64

    init(
        target: ContentSubmissionTarget,
        editor: ContentComposerEditor,
        onCancel: @escaping () -> Void,
        onSaveDraft: SaveDraftAction?,
        onSend: @escaping SendAction,
        onSent: @escaping (ContentSubmissionReceipt) -> Void = { _ in }
    ) {
        self.target = target
        self.onCancel = onCancel
        self.onSaveDraft = onSaveDraft
        self.onSend = onSend
        self.onSent = onSent
        self.editor = editor
    }

    private var emoticonAnimation: Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.2)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { window in
                editorLayout(in: window.size)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(target.kind.navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { navigationToolbar }
            .compatibleOnChange(of: focusedField) { _, field in
                editor.editingField = field
                guard field != nil, editor.showsEmoticons else { return }
                withAnimation(emoticonAnimation) {
                    editor.showsEmoticons = false
                }
            }
        }
        .confirmationDialog(
            onSaveDraft == nil ? "放弃本次临时编辑？" : "保存未发送的更改？",
            isPresented: $showsUnsavedChangesConfirmation,
            titleVisibility: .visible
        ) {
            if onSaveDraft != nil {
                Button("保存草稿并关闭") {
                    persistDraft(thenClose: true)
                }
            }
            Button("放弃更改", role: .destructive) {
                closeProgrammatically()
            }
            Button("继续编辑") {}
        } message: {
            Text(onSaveDraft == nil
                 ? "退出后本次内容无法恢复。原草稿不会改变。"
                 : "保存后可在同一位置继续编辑。放弃后，本次未保存的更改无法恢复。")
        }
        .background {
            ContentComposerDismissObserver(
                gate: dismissalGate,
                canDismiss: allowsDismissal,
                onFirstAppearance: {
                    if let field = editor.editingField, focusedField == nil, !editor.showsEmoticons {
                        focusedField = field
                    }
                },
                onAttempt: requestClose,
                onDismissed: onCancel
            )
        }
        .compatibleOnChange(of: photoSelection) { _, newValue in
            preparePhotoSelection(newValue)
        }
    }

    private func editorLayout(in size: CGSize) -> some View {
        // Some landscape phones have less than 90 pt above the keyboard.
        // If a line of large text and a 44 pt control row won't both fit,
        // put the controls beside the editor. Keep the text views alive.
        let beside = size.height < 118 && size.width >= 520 && !editor.showsEmoticons
        let layout = beside
            ? AnyLayout(HStackLayout(spacing: 0))
            : AnyLayout(VStackLayout(spacing: 0))

        return layout {
            GeometryReader { viewport in
                fields(in: viewport.size)
            }
            if beside {
                actions
                    .labelStyle(.iconOnly)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .fixedSize()
                    .padding(.trailing, 12)
            } else {
                VStack(spacing: 0) {
                    if editor.showsEmoticons {
                        Divider()
                        emoticonSection
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    actionBar
                }
                .background(.bar)
            }
        }
    }

    private func fields(in size: CGSize) -> some View {
        let showsPhotos = !editor.attachments.isEmpty || editor.photoLoadProgress != nil
        let layout = ContentComposerFieldLayout(
            availableHeight: size.height,
            preferredHeight: editorMinimumHeight,
            labelHeight: replyLabelHeight,
            showsPhotos: showsPhotos
        )
        let compact = layout.compact
        let sideBySide = compact && size.width >= 440 && target.kind == .newThread
        let inputs = sideBySide
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: compact ? 8 : 20))

        return ScrollView {
            VStack(alignment: .leading, spacing: layout.spacing) {
                if !compact { contextSection }

                inputs {
                    if target.kind == .newThread {
                        titleSection(compact: compact)
                            .frame(width: sideBySide ? min(240, size.width / 3) : nil)
                    }

                    bodySection(height: layout.bodyHeight, compact: compact)
                }

                if compact { contextSection }
                if showsPhotos {
                    attachmentSection
                }
                statusSection
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, compact ? 2 : layout.spacing)
        }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("content-composer-scroll-view")
    }

    @ViewBuilder
    private var contextSection: some View {
        if onSaveDraft == nil {
            Label("临时编辑不会保存更改。发送或退出后，原草稿仍会保留。", systemImage: "exclamationmark.triangle")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("content-composer-temporary-notice")
        }
        Text(target.prompt)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var titleInput: some View {
        if #available(iOS 26.0, *) {
            ComposerInputSelection(editor: editor, field: .title, value: $editor.title) { text, selection in
                TextField("请输入帖子标题", text: text, selection: selection, axis: .vertical)
            }
        } else {
            TextField("请输入帖子标题", text: $editor.title, axis: .vertical)
        }
    }

    @ViewBuilder
    private var bodyInput: some View {
        if #available(iOS 26.0, *) {
            ComposerInputSelection(editor: editor, field: .body, value: $editor.bodyText) { text, selection in
                TextEditor(text: text, selection: selection)
            }
        } else {
            TextEditor(text: $editor.bodyText)
        }
    }

    private var titleHeading: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("标题")
                .font(.headline)
            Spacer(minLength: 12)
            characterCounter(
                editor.title.count,
                limit: ContentSubmissionPolicy.maximumTitleCharacters
            )
        }
    }

    // The text controls only receive touches inside their native bounds.
    // Focus from the surrounding padding without intercepting caret gestures.
    private func inputBackground(for field: ContentComposerField) -> some View {
        Color(uiColor: .secondarySystemGroupedBackground)
            .contentShape(Rectangle())
            .onTapGesture { focusedField = field }
            .accessibilityHidden(true)
    }

    private func titleSection(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !compact { titleHeading }

            titleInput
                .textFieldStyle(.plain)
                .font(.body)
                .lineLimit(1...3)
                .focused($focusedField, equals: .title)
                .submitLabel(.next)
                .onSubmit { focusedField = .body }
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .frame(minHeight: 44)
                .background { inputBackground(for: .title) }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Color(uiColor: .separator), lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
                .accessibilityLabel("帖子标题")
            if compact { titleHeading }
        }
    }

    private var bodyHeading: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("正文")
                .font(.headline)
            Spacer(minLength: 12)
            characterCounter(
                editor.bodyText.count,
                limit: ContentSubmissionPolicy.maximumBodyCharacters
            )
        }
    }

    private func bodySection(height: CGFloat, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: ContentComposerFieldLayout.bodyHeadingGap) {
            if !compact { bodyHeading }

            ZStack(alignment: .topLeading) {
                if editor.bodyText.isEmpty {
                    Text(target.kind == .newThread ? "请输入帖子正文" : "请输入回复内容")
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, compact ? 8 : 14)
                        .allowsHitTesting(false)
                }

                bodyInput
                    .font(.body)
                    .focused($focusedField, equals: .body)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 8)
                    .padding(.vertical, compact ? 0 : 6)
                    .frame(height: height)
                    .accessibilityLabel("正文内容")
            }
            .background { inputBackground(for: .body) }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color(uiColor: .separator), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
            if compact { bodyHeading }
        }
    }

    private var attachmentSection: some View {
        VStack(alignment: .leading, spacing: ContentComposerFieldLayout.photoHeadingGap) {
            HStack(alignment: .firstTextBaseline) {
                Text("图片")
                    .font(.headline)
                Spacer(minLength: 12)
                Text("\(editor.attachments.count)/\(ContentSubmissionPolicy.maximumImages)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(editor.attachments) { attachment in
                        ContentComposerAttachmentView(attachment: attachment) {
                            removeAttachment(id: attachment.id)
                        }
                    }

                    if let progress = editor.photoLoadProgress {
                        VStack(spacing: 8) {
                            ProgressView()
                            Text("\(progress.completed)/\(progress.total)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .frame(
                            width: ContentComposerFieldLayout.thumbnailSize,
                            height: ContentComposerFieldLayout.thumbnailSize
                        )
                        .background(Color(uiColor: .secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("正在处理图片")
                        .accessibilityValue("已完成 \(progress.completed) 张，共 \(progress.total) 张")
                    }
                }
                .padding(.vertical, ContentComposerFieldLayout.thumbnailInset)
            }
            .scrollIndicators(.hidden)
        }
    }

    private var emoticonSection: some View {
        let short = verticalSizeClass == .compact
        return VStack(alignment: .leading, spacing: 10) {
            if !short {
                HStack {
                    Text("表情").font(.headline)
                    Spacer()
                    closeEmoticons
                }
            }
            // A separate heading can push the text behind the panel on a
            // landscape phone. Keep both rows and move Close beside them.
            HStack(spacing: 8) {
                emoticonGrid
                if short { closeEmoticons }
            }
        }
    }

    private var closeEmoticons: some View {
        Button {
            editor.showsEmoticons = false
        } label: {
            Image(systemName: "xmark")
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("收起表情")
    }

    private var emoticonGrid: some View {
        ScrollView(.horizontal) {
            LazyHGrid(
                rows: [GridItem(.fixed(44), spacing: 8), GridItem(.fixed(44), spacing: 8)],
                spacing: 8
            ) {
                ForEach(ContentComposerEmoticonCatalog.entries) { entry in
                    ContentComposerEmoticonButton(entry: entry) {
                        editor.bodyText = ContentComposerPolicy.appendingEmoticon(
                            entry.token,
                            to: editor.bodyText
                        )
                    }
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
        .frame(height: 98)
    }

    @ViewBuilder
    private var statusSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let attachmentErrorMessage = editor.attachmentErrorMessage {
                ContentComposerStatusView(
                    message: attachmentErrorMessage,
                    systemImage: "photo.badge.exclamationmark",
                    tint: .red
                )
            }

            if let statusMessage = editor.draftStatusMessage {
                ContentComposerStatusView(
                    message: statusMessage,
                    systemImage: "doc.badge.checkmark",
                    tint: .secondary
                )
            }

            switch editor.submissionState {
            case .idle, .submitting:
                EmptyView()
            case .sent:
                ContentComposerStatusView(
                    message: "发送成功",
                    systemImage: "checkmark.circle.fill",
                    tint: .green
                )
            case let .failed(message):
                ContentComposerStatusView(
                    message: message,
                    systemImage: "exclamationmark.triangle.fill",
                    tint: .red
                )
                .accessibilityIdentifier("content-composer-submission-error")
            }
        }
    }

    @ToolbarContentBuilder
    private var navigationToolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("取消", action: requestClose)
                .disabled(isBusy)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityHint(isBusy ? "发送或保存完成后可取消" : "关闭编辑器")
        }

        ToolbarItem(placement: .confirmationAction) {
            Button(action: submit) {
                if editor.submissionState == .submitting {
                    ProgressView()
                        .controlSize(.small)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel("正在发送")
                } else {
                    Text("发送")
                        .fontWeight(.semibold)
                        .frame(minWidth: 44, minHeight: 44)
                }
            }
            .disabled(canSubmit == false)
            .accessibilityHint(canSubmit ? "发送当前内容" : sendDisabledReason)
        }
    }

    private var actionBar: some View {
        // When the keyboard leaves little vertical space, a second row can
        // squeeze the buttons into each other. Drop decorative icons first.
        ViewThatFits(in: .horizontal) {
            actions
            actions.labelStyle(.titleOnly)
            HStack(spacing: 4) {
                mediaButton.labelStyle(.iconOnly)
                emoticonButton.labelStyle(.iconOnly)
                Spacer(minLength: 8)
                draftButton.labelStyle(.titleOnly)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
        .dynamicTypeSize(...(verticalSizeClass == .compact ? DynamicTypeSize.accessibility2 : .accessibility5))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 12)
        .padding(.vertical, verticalSizeClass == .compact ? 2 : 6)
        .background(.bar)
        .overlay(alignment: .top) {
            Divider()
        }
    }

    private var actions: some View {
        HStack(spacing: 4) {
            mediaButton
            emoticonButton
            Spacer(minLength: 8)
            draftButton
        }
    }

    @ViewBuilder
    private var mediaButton: some View {
        let remaining = ContentComposerPolicy.remainingImageSlots(
            currentCount: editor.attachments.count,
            kind: target.kind
        )
        if target.kind == .newThread {
            EmptyView()
        } else if remaining > 0 {
            PhotosPicker(
                selection: $photoSelection,
                maxSelectionCount: remaining,
                matching: .images,
                preferredItemEncoding: .current
            ) {
                Label("图片", systemImage: "photo.on.rectangle.angled")
                    .frame(minWidth: 44, minHeight: 44)
                    .padding(.horizontal, 8)
                    .contentShape(Rectangle())
            }
            .disabled(isBusy || editor.photoLoadProgress != nil)
            .accessibilityHint("还可添加 \(remaining) 张")
        } else {
            Label("图片", systemImage: "photo.on.rectangle.angled")
                .foregroundStyle(.tertiary)
                .frame(minHeight: 44)
                .padding(.horizontal, 8)
                .accessibilityLabel("图片数量已达上限")
        }
    }

    private var emoticonButton: some View {
        Button {
            withAnimation(emoticonAnimation) {
                if editor.showsEmoticons {
                    editor.showsEmoticons = false
                } else {
                    focusedField = nil
                    editor.showsEmoticons = true
                }
            }
        } label: {
            Label("表情", systemImage: "face.smiling")
                .frame(minWidth: 44, minHeight: 44)
                .padding(.horizontal, 8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isBusy || editor.photoLoadProgress != nil)
        .accessibilityValue(editor.showsEmoticons ? "已展开" : "已收起")
    }

    @ViewBuilder
    private var draftButton: some View {
        if onSaveDraft == nil {
            Text("临时编辑")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else {
            saveDraftButton
        }
    }

    private var saveDraftButton: some View {
        Button(action: saveDraft) {
            if editor.isSavingDraft {
                ProgressView()
                    .controlSize(.small)
                    .frame(minWidth: 88, minHeight: 44)
                    .accessibilityLabel("正在保存草稿")
            } else {
                Label("保存草稿", systemImage: "doc.badge.plus")
                    .frame(minWidth: 44, minHeight: 44)
                    .padding(.horizontal, 8)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .disabled(isBusy || editor.photoLoadProgress != nil)
    }

    private var currentRequest: ContentSubmissionRequest {
        ContentSubmissionRequest(
            target: target,
            title: editor.title,
            body: editor.bodyText,
            images: editor.attachments
        )
    }

    private var currentSnapshot: ContentComposerSnapshot {
        ContentComposerSnapshot(title: editor.title, body: editor.bodyText, images: editor.attachments)
    }

    private var hasUnsavedChanges: Bool {
        currentSnapshot != editor.savedSnapshot
    }

    private var isBusy: Bool {
        editor.submissionState == .submitting || editor.isSavingDraft
    }

    private var allowsDismissal: Bool {
        isBusy == false && (hasUnsavedChanges == false || editor.submissionState.didSucceed)
    }

    private var canSubmit: Bool {
        guard isBusy == false,
              editor.photoLoadProgress == nil,
              editor.submissionState.didSucceed == false else {
            return false
        }
        return ContentComposerPolicy.validationMessage(for: currentRequest) == nil
    }

    private var sendDisabledReason: String {
        if editor.submissionState.didSucceed {
            return "内容已发送"
        }
        if editor.photoLoadProgress != nil {
            return "图片仍在处理中"
        }
        return ContentComposerPolicy.validationMessage(for: currentRequest) ?? "暂时无法发送"
    }

    private func characterCounter(_ count: Int, limit: Int) -> some View {
        Text("\(count)/\(limit)")
            .font(.caption.monospacedDigit())
            .foregroundStyle(count > limit ? Color.red : Color.secondary)
            .accessibilityLabel("已输入 \(count) 个字符，上限 \(limit) 个字符")
    }

    private func submit() {
        guard isBusy == false, editor.submissionState.didSucceed == false else { return }
        let request = currentRequest
        if let message = ContentComposerPolicy.validationMessage(for: request) {
            editor.submissionState = .failed(message)
            return
        }

        focusedField = nil
        editor.draftStatusMessage = nil
        editor.submissionState = .submitting
        Task {
            do {
                let receipt = try await onSend(request)
                // A successful write is irreversible. Consume its receipt even
                // if SwiftUI cancelled the view-owned caller while it awaited.
                editor.submissionState = .sent(receipt)
                dismissalGate.allowProgrammaticDismissal()
                onSent(receipt)
            } catch is CancellationError {
                editor.submissionState = .idle
            } catch {
                editor.submissionState = .failed(error.localizedDescription)
            }
        }
    }

    private func saveDraft() {
        persistDraft(thenClose: false)
    }

    private func requestClose() {
        guard isBusy == false else { return }
        guard hasUnsavedChanges else {
            closeProgrammatically()
            return
        }
        focusedField = nil
        showsUnsavedChangesConfirmation = true
    }

    private func persistDraft(thenClose: Bool) {
        guard let onSaveDraft, isBusy == false, editor.photoLoadProgress == nil else { return }
        let request = currentRequest
        editor.isSavingDraft = true
        editor.draftStatusMessage = nil
        Task {
            var didSave = false
            do {
                try await onSaveDraft(request)
                // Once persistence reports success, consume it even if the
                // view-owned task was cancelled during the final disk write.
                editor.savedSnapshot = ContentComposerSnapshot(
                    title: request.title,
                    body: request.body,
                    images: request.images
                )
                editor.draftStatusMessage = "草稿已保存"
                didSave = true
            } catch is CancellationError {
                // The caller owns cancellation; do not turn it into an error banner.
            } catch {
                editor.draftStatusMessage = "草稿保存失败：\(error.localizedDescription)"
            }
            editor.isSavingDraft = false
            if thenClose, didSave {
                DispatchQueue.main.async {
                    closeProgrammatically()
                }
            }
        }
    }

    private func closeProgrammatically() {
        dismissalGate.allowProgrammaticDismissal()
        onCancel()
    }

    private func preparePhotoSelection(_ selection: [PhotosPickerItem]) {
        guard !selection.isEmpty else { return }
        photoSelection = []
        editor.importPhotos(count: selection.count, kind: target.kind) { index in
            guard let data = try await selection[index].loadTransferable(type: Data.self) else {
                throw ContentSubmissionValidationError.invalidImage
            }
            try Task.checkCancellation()
            return try await Task.detached(priority: .userInitiated) {
                try ContentComposerImageDecoder.decode(data)
            }.value
        }
    }

    private func removeAttachment(id: UUID) {
        editor.attachments.removeAll { $0.id == id }
        editor.attachmentErrorMessage = nil
        if editor.submissionState.didSucceed == false {
            editor.submissionState = .idle
        }
    }
}

fileprivate struct ContentComposerSnapshot: Equatable {
    var title: String
    var body: String
    var images: [ContentSubmissionImage]
}

private struct ContentComposerDismissObserver: UIViewControllerRepresentable {
    let gate: ContentComposerDismissalGate
    let canDismiss: Bool
    let onFirstAppearance: () -> Void
    let onAttempt: () -> Void
    let onDismissed: () -> Void

    func makeUIViewController(context: Context) -> ObserverViewController {
        let controller = ObserverViewController()
        controller.onFirstAppearance = onFirstAppearance
        controller.update(
            gate: gate,
            canDismiss: canDismiss,
            onAttempt: onAttempt,
            onDismissed: onDismissed
        )
        return controller
    }

    func updateUIViewController(_ controller: ObserverViewController, context: Context) {
        controller.update(
            gate: gate,
            canDismiss: canDismiss,
            onAttempt: onAttempt,
            onDismissed: onDismissed
        )
    }

    static func dismantleUIViewController(
        _ controller: ObserverViewController,
        coordinator: ()
    ) {
        controller.detach()
    }

    @MainActor
    final class ObserverViewController: UIViewController, UIAdaptivePresentationControllerDelegate {
        var onFirstAppearance: (() -> Void)?
        private weak var gate: ContentComposerDismissalGate?
        private var canDismiss = true
        private var onAttempt: () -> Void = {}
        private var onDismissed: () -> Void = {}
        private weak var observedPresentationController: UIPresentationController?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            attachToPresentationController()
            onFirstAppearance?()
            onFirstAppearance = nil
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            DispatchQueue.main.async { [weak self] in
                self?.attachToPresentationController()
            }
        }

        func update(
            gate: ContentComposerDismissalGate,
            canDismiss: Bool,
            onAttempt: @escaping () -> Void,
            onDismissed: @escaping () -> Void
        ) {
            self.gate = gate
            self.canDismiss = canDismiss
            gate.updateInteractiveDismissal(canDismiss)
            self.onAttempt = onAttempt
            self.onDismissed = onDismissed
            DispatchQueue.main.async { [weak self] in
                self?.attachToPresentationController()
            }
        }

        func detach() {
            if observedPresentationController?.delegate === self {
                observedPresentationController?.delegate = nil
            }
            observedPresentationController = nil
        }

        func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
            gate?.allowsDismissal ?? canDismiss
        }

        func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
            onAttempt()
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            onDismissed()
        }

        private func attachToPresentationController() {
            var candidate: UIViewController? = self
            var enclosingPresentationController: UIPresentationController?
            while let controller = candidate {
                if let presentationController = controller.presentationController {
                    enclosingPresentationController = presentationController
                }
                candidate = controller.parent
            }
            guard let enclosingPresentationController else { return }
            if observedPresentationController !== enclosingPresentationController {
                detach()
                observedPresentationController = enclosingPresentationController
            }
            enclosingPresentationController.delegate = self
        }
    }
}

@MainActor
private final class ContentComposerDismissalGate: ObservableObject {
    private var allowsInteractiveDismissal = true
    private var allowsProgrammaticDismissal = false

    var allowsDismissal: Bool {
        allowsProgrammaticDismissal || allowsInteractiveDismissal
    }

    func updateInteractiveDismissal(_ isAllowed: Bool) {
        allowsInteractiveDismissal = isAllowed
    }

    func allowProgrammaticDismissal() {
        allowsProgrammaticDismissal = true
    }
}

struct ContentComposerFieldLayout {
    static let bodyHeadingGap: CGFloat = 8
    static let photoHeadingGap: CGFloat = 10
    static let thumbnailSize: CGFloat = 88
    static let thumbnailInset: CGFloat = 2

    let compact: Bool
    let spacing: CGFloat
    let bodyHeight: CGFloat

    init(availableHeight: CGFloat, preferredHeight: CGFloat, labelHeight: CGFloat, showsPhotos: Bool) {
        compact = availableHeight < max(220, preferredHeight + 40)
        let normal = min(max(preferredHeight, 132), max(64, availableHeight - 4))
        guard showsPhotos, !compact else {
            spacing = compact ? 8 : 20
            bodyHeight = normal
            return
        }

        // Keep the cursor and photo row above the toolbar. Tighten the two
        // outer margins and two section gaps before shortening the editor.
        // Wrapped prompts and very large text can still scroll.
        let photoRow = Self.thumbnailSize + 2 * Self.thumbnailInset
        let room = availableHeight - labelHeight - Self.bodyHeadingGap - Self.photoHeadingGap - photoRow
        spacing = min(20, max(8, (room - normal) / 4))
        let minimumWritingHeight: CGFloat = 88
        bodyHeight = min(normal, max(minimumWritingHeight, room - 4 * spacing))
    }
}

enum ContentComposerPolicy {
    static func showsTitle(for kind: ContentSubmissionKind) -> Bool {
        kind == .newThread
    }

    static func maximumImages(for kind: ContentSubmissionKind) -> Int {
        kind == .newThread ? 0 : ContentSubmissionPolicy.maximumImages
    }

    static func remainingImageSlots(currentCount: Int, kind: ContentSubmissionKind) -> Int {
        max(0, maximumImages(for: kind) - max(0, currentCount))
    }

    static func validationMessage(for request: ContentSubmissionRequest) -> String? {
        do {
            try ContentSubmissionPolicy.validate(request)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    static func appendingEmoticon(_ token: String, to text: String) -> String {
        guard text.isEmpty == false else { return token }
        guard let last = text.last, last.isWhitespace == false else { return text + token }
        return text + " " + token
    }
}

enum ContentComposerImageDecoder {
    static func decode(_ data: Data) throws -> ContentSubmissionImage {
        let sanitizedData = try ContentSubmissionImageSanitizer.sanitize(data)
        let metadata = try ContentSubmissionImageInspector.inspect(sanitizedData)

        return ContentSubmissionImage(
            data: sanitizedData,
            pixelWidth: metadata.pixelWidth,
            pixelHeight: metadata.pixelHeight,
            mimeType: metadata.mimeType
        )
    }

    static func thumbnailData(from data: Data, maximumPixelSize: Int = 240) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, maximumPixelSize),
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: thumbnail).jpegData(compressionQuality: 0.82)
    }
}

enum ContentSubmissionImageSanitizer {
    private static let destinationTypeIdentifiers = Set(
        CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
    )

    static func sanitize(_ data: Data) throws -> Data {
        _ = try ContentSubmissionImageInspector.inspect(data)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let sourceTypeIdentifier = CGImageSourceGetType(source) as String? else {
            throw ContentSubmissionValidationError.invalidImage
        }

        let frameCount = CGImageSourceGetCount(source)
        guard frameCount > 0,
              let firstFrame = normalizedFrame(from: source, at: 0) else {
            throw ContentSubmissionValidationError.invalidImage
        }
        let destinationTypeIdentifier = destinationTypeIdentifier(
            sourceTypeIdentifier: sourceTypeIdentifier,
            frameCount: frameCount,
            firstFrame: firstFrame
        )
        let sanitizedData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            sanitizedData,
            destinationTypeIdentifier as CFString,
            frameCount,
            nil
        ) else {
            throw ContentSubmissionValidationError.invalidImage
        }

        if let properties = containerProperties(
            from: source,
            destinationTypeIdentifier: destinationTypeIdentifier
        ) {
            CGImageDestinationSetProperties(destination, properties as CFDictionary)
        }

        for index in 0..<frameCount {
            guard let frame = index == 0 ? firstFrame : normalizedFrame(from: source, at: index) else {
                throw ContentSubmissionValidationError.invalidImage
            }
            let properties = frameProperties(
                from: source,
                at: index,
                destinationTypeIdentifier: destinationTypeIdentifier
            )
            CGImageDestinationAddImage(destination, frame, properties as CFDictionary)
        }

        guard CGImageDestinationFinalize(destination) else {
            throw ContentSubmissionValidationError.invalidImage
        }
        let result = sanitizedData as Data
        _ = try ContentSubmissionImageInspector.inspect(result)
        return result
    }

    private static func destinationTypeIdentifier(
        sourceTypeIdentifier: String,
        frameCount: Int,
        firstFrame: CGImage
    ) -> String {
        if destinationTypeIdentifiers.contains(sourceTypeIdentifier) {
            return sourceTypeIdentifier
        }
        if frameCount > 1, destinationTypeIdentifiers.contains(UTType.gif.identifier) {
            return UTType.gif.identifier
        }
        if hasAlpha(firstFrame) {
            return UTType.png.identifier
        }
        return UTType.jpeg.identifier
    }

    private static func normalizedFrame(from source: CGImageSource, at index: Int) -> CGImage? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0,
              height > 0,
              width <= ContentSubmissionPolicy.maximumPixelDimension,
              height <= ContentSubmissionPolicy.maximumPixelDimension,
              Int64(width) * Int64(height) <= Int64(ContentSubmissionPolicy.maximumPixelCount) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height),
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
    }

    private static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .alphaOnly, .first, .last, .premultipliedFirst, .premultipliedLast:
            return true
        case .none, .noneSkipFirst, .noneSkipLast:
            return false
        @unknown default:
            return true
        }
    }

    private static func containerProperties(
        from source: CGImageSource,
        destinationTypeIdentifier: String
    ) -> [CFString: Any]? {
        guard let sourceProperties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any] else {
            return nil
        }
        if destinationTypeIdentifier == UTType.gif.identifier,
           let sourceGIF = sourceProperties[kCGImagePropertyGIFDictionary] as? [CFString: Any],
           let loopCount = sourceGIF[kCGImagePropertyGIFLoopCount] as? NSNumber {
            return [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFLoopCount: loopCount
                ]
            ]
        }
        if destinationTypeIdentifier == UTType.png.identifier,
           let sourcePNG = sourceProperties[kCGImagePropertyPNGDictionary] as? [CFString: Any],
           let loopCount = sourcePNG[kCGImagePropertyAPNGLoopCount] as? NSNumber {
            return [
                kCGImagePropertyPNGDictionary: [
                    kCGImagePropertyAPNGLoopCount: loopCount
                ]
            ]
        }
        return nil
    }

    private static func frameProperties(
        from source: CGImageSource,
        at index: Int,
        destinationTypeIdentifier: String
    ) -> [CFString: Any] {
        var result: [CFString: Any] = [
            kCGImagePropertyOrientation: 1,
            kCGImageDestinationLossyCompressionQuality: 0.92
        ]
        guard let sourceProperties = CGImageSourceCopyPropertiesAtIndex(
            source,
            index,
            nil
        ) as? [CFString: Any] else {
            return result
        }

        if destinationTypeIdentifier == UTType.gif.identifier,
           let sourceGIF = sourceProperties[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
            var gif: [CFString: Any] = [:]
            copyNumber(kCGImagePropertyGIFDelayTime, from: sourceGIF, to: &gif)
            copyNumber(kCGImagePropertyGIFUnclampedDelayTime, from: sourceGIF, to: &gif)
            if gif.isEmpty == false {
                result[kCGImagePropertyGIFDictionary] = gif
            }
        } else if destinationTypeIdentifier == UTType.png.identifier,
                  let sourcePNG = sourceProperties[kCGImagePropertyPNGDictionary] as? [CFString: Any] {
            var png: [CFString: Any] = [:]
            copyNumber(kCGImagePropertyAPNGDelayTime, from: sourcePNG, to: &png)
            copyNumber(kCGImagePropertyAPNGUnclampedDelayTime, from: sourcePNG, to: &png)
            if png.isEmpty == false {
                result[kCGImagePropertyPNGDictionary] = png
            }
        }
        return result
    }

    private static func copyNumber(
        _ key: CFString,
        from source: [CFString: Any],
        to destination: inout [CFString: Any]
    ) {
        if let value = source[key] as? NSNumber {
            destination[key] = value
        }
    }
}

// Keep text and selection in the same SwiftUI transaction. Pairing a local
// selection with an external @Published string can replay an older value
// during fast input. Older systems use the fields' native selection.
@available(iOS 26.0, *)
private struct ComposerInputSelection<Content: View>: View {
    let editor: ContentComposerEditor
    let field: ContentComposerField
    let content: (Binding<String>, Binding<TextSelection?>) -> Content
    @Binding private var value: String
    @State private var text: String
    @State private var selection: TextSelection?

    init(
        editor: ContentComposerEditor,
        field: ContentComposerField,
        value: Binding<String>,
        content: @escaping (Binding<String>, Binding<TextSelection?>) -> Content
    ) {
        self.editor = editor
        self.field = field
        self.content = content
        _value = value
        _text = State(initialValue: value.wrappedValue)
        _selection = State(initialValue: editor.selection(in: field).map { TextSelection(range: $0) })
    }

    var body: some View {
        content($text, $selection)
            .onChange(of: text) { _, newText in
                if value != newText { value = newText }
            }
            .onChange(of: value) { _, newValue in
                // The emoticon picker edits the draft outside the field.
                guard value == newValue, text != newValue else { return }
                selection = nil
                text = newValue
            }
            .onChange(of: selection) { _, selection in
                guard let selection, case let .selection(range) = selection.indices else { return }
                editor.rememberSelection(range, in: field)
            }
    }
}

enum ContentComposerField: Hashable {
    case title
    case body
}

fileprivate enum ContentComposerSubmissionState: Equatable {
    case idle
    case submitting
    case sent(ContentSubmissionReceipt)
    case failed(String)

    var didSucceed: Bool {
        if case .sent = self { return true }
        return false
    }
}

private struct ContentComposerEmoticon: Identifiable, Equatable, Sendable {
    let imageName: String
    let label: String
    let token: String

    var id: String { imageName }
}

private enum ContentComposerEmoticonCatalog {
    private static let imageNumbers = Array(1...50) + Array(77...84) + [89]

    static let entries: [ContentComposerEmoticon] = imageNumbers.compactMap { number in
        let imageName = "image_emoticon\(number)"
        guard TiebaEmoticon.imageName(for: imageName) != nil else { return nil }
        let displayText = TiebaEmoticon.displayText(for: imageName)
        let label = String(displayText.dropFirst().dropLast())
        return ContentComposerEmoticon(
            imageName: imageName,
            label: label,
            token: "#(\(label))"
        )
    }
}

private struct ContentComposerEmoticonButton: View {
    let entry: ContentComposerEmoticon
    let action: () -> Void

    @StateObject private var artwork: TiebaEmoticonArtworkObserver

    init(entry: ContentComposerEmoticon, action: @escaping () -> Void) {
        self.entry = entry
        self.action = action
        _artwork = StateObject(wrappedValue: TiebaEmoticonArtworkObserver(
            imageNames: [entry.imageName]
        ))
    }

    var body: some View {
        let _ = artwork.revision
        Button(action: action) {
            Group {
                if let image = TiebaEmoticon.cachedImage(for: entry.imageName) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .padding(6)
                } else {
                    Text(entry.label)
                        .font(.caption2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(4)
                }
            }
            .frame(width: 44, height: 44)
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("插入\(entry.label)表情")
        .accessibilityIdentifier("content-composer-emoticon-\(entry.imageName)")
    }
}

private struct ContentComposerAttachmentView: View {
    let attachment: ContentSubmissionImage
    let onRemove: () -> Void

    @State private var thumbnail: UIImage?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                } else {
                    Color(uiColor: .tertiarySystemFill)
                        .overlay { ProgressView() }
                }
            }
            .frame(
                width: ContentComposerFieldLayout.thumbnailSize,
                height: ContentComposerFieldLayout.thumbnailSize
            )
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.65))
                    .frame(width: 44, height: 44, alignment: .topTrailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("移除图片")
        }
        .frame(
            width: ContentComposerFieldLayout.thumbnailSize,
            height: ContentComposerFieldLayout.thumbnailSize
        )
        .accessibilityElement(children: .contain)
        .task(id: attachment.id) {
            let data = attachment.data
            let thumbnailData = await Task.detached(priority: .utility) {
                ContentComposerImageDecoder.thumbnailData(from: data)
            }.value
            guard Task.isCancelled == false, let thumbnailData else { return }
            thumbnail = UIImage(data: thumbnailData)
        }
    }
}

private struct ContentComposerStatusView: View {
    let message: String
    let systemImage: String
    let tint: Color

    var body: some View {
        Label(message, systemImage: systemImage)
            .font(.footnote)
            .foregroundStyle(tint)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
    }
}
