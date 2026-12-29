import SwiftUI

enum ThreadDetailInitialDestination: Hashable {
    case replies
}

/// Identity of a thread shown in the trailing detail column of the
/// regular-width reader layout.
struct ReaderSplitThreadRoute: Hashable {
    let threadID: Int64
    let forumID: Int64?
    let initialPostID: UInt64?
    let initialDestination: ThreadDetailInitialDestination?
    let ownThreadDeletionTarget: OwnThreadDeletionTarget?
    let mainPostFallback: ThreadMainPostFallback?

    init(
        threadID: Int64,
        forumID: Int64?,
        initialPostID: UInt64? = nil,
        initialDestination: ThreadDetailInitialDestination? = nil,
        ownThreadDeletionTarget: OwnThreadDeletionTarget? = nil,
        mainPostFallback: ThreadMainPostFallback? = nil
    ) {
        self.threadID = threadID
        self.forumID = forumID
        self.initialPostID = initialPostID
        self.initialDestination = initialDestination
        self.ownThreadDeletionTarget = ownThreadDeletionTarget
        self.mainPostFallback = mainPostFallback
    }
}

/// Action injected into the leading column of `ReaderSplitLayout`. Thread
/// lists that find it hand thread opens to the shared detail column instead
/// of pushing onto their local stack. The detail column deliberately leaves
/// it unset so lists pushed inside the detail column keep plain pushes.
struct ReaderSplitOpenThreadAction {
    let open: (ReaderSplitThreadRoute) -> Void

    func callAsFunction(_ route: ReaderSplitThreadRoute) {
        open(route)
    }
}

private struct ReaderSplitOpenThreadKey: EnvironmentKey {
    static var defaultValue: ReaderSplitOpenThreadAction? { nil }
}

private struct ReaderSplitListColumnKey: EnvironmentKey {
    static let defaultValue = false
}

private struct ReaderSelectedThreadKey: EnvironmentKey {
    static let defaultValue: Int64? = nil
}

private struct ReaderSingleColumnKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var readerSelectedThreadID: Int64? {
        get { self[ReaderSelectedThreadKey.self] }
        set { self[ReaderSelectedThreadKey.self] = newValue }
    }

    var readerSingleColumn: Bool {
        get { self[ReaderSingleColumnKey.self] }
        set { self[ReaderSingleColumnKey.self] = newValue }
    }

    // Navigation, search and selection transfer must agree on the same layout.
    var readerLayoutClass: UserInterfaceSizeClass? {
        // At accessibility sizes a 320 pt list truncates even short titles.
        readerSingleColumn || dynamicTypeSize.isAccessibilitySize ? .compact : horizontalSizeClass
    }

    var readerSplitOpenThread: ReaderSplitOpenThreadAction? {
        get { self[ReaderSplitOpenThreadKey.self] }
        set { self[ReaderSplitOpenThreadKey.self] = newValue }
    }

    var isReaderSplitListColumn: Bool {
        get { self[ReaderSplitListColumnKey.self] }
        set { self[ReaderSplitListColumnKey.self] = newValue }
    }
}

enum ReaderNavigationPolicy {
    // With a preferred compact column, one split view owns both layouts.
    // On iOS 16 the compact stack still needs an explicit route transfer.
    static var usesStableColumns: Bool {
        if #available(iOS 17.0, *) { return true }
        return false
    }
}

enum ReaderSplitColumnWidthPolicy {
    static let minimumListWidth: CGFloat = 320
    private static let maximumListWidth: CGFloat = 560
    private static let minimumDetailWidth: CGFloat = 440
    private static let listFraction: CGFloat = 0.4

    static func supportsSplit(in size: CGSize) -> Bool {
        size.width.isFinite && size.height.isFinite && size.height >= 500
            && size.width >= minimumListWidth + minimumDetailWidth
    }

    static func maximumWidth(containerWidth: CGFloat) -> CGFloat {
        guard containerWidth.isFinite else { return minimumListWidth }
        return max(minimumListWidth, min(maximumListWidth, containerWidth - minimumDetailWidth))
    }

    static func preferredWidth(containerWidth: CGFloat) -> CGFloat {
        guard containerWidth.isFinite, containerWidth > 0 else { return 400 }
        let maximumLeavingDetail = max(containerWidth - minimumDetailWidth, 0)
        return min(
            max(containerWidth * listFraction, minimumListWidth),
            min(maximumListWidth, maximumLeavingDetail)
        )
    }
}

/// Detail-column resting state before any thread is selected.
struct ReaderSplitDetailPlaceholder: View {
    var body: some View {
        CompatibleUnavailableView(
            "选择一个帖子开始阅读",
            systemImage: "text.bubble",
            description: Text("从左侧列表中打开的帖子会显示在这里。")
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(TiebaPureTheme.ColorToken.readerGroupedBackground)
        .accessibilityIdentifier("split-detail-placeholder")
    }
}

/// The sidebar hosts the tab's list and its nested navigation. Keep the
/// selected thread and search in the same detail hierarchy through each
/// resize so the system can move the live view between displays.
struct ReaderSplitLayout<Route: Hashable, ListColumn: View>: View {
    @Environment(\.readerLayoutClass) private var readerLayoutClass

    let account: Account?
    @Binding private var navigationPath: [Route]
    @Binding private var detailPath: [ReaderSplitThreadRoute]
    @Binding private var showsSearch: Bool
    private let openThreadInDetail: (ReaderSplitThreadRoute) -> Void
    private let openThreadInCompact: (ReaderSplitThreadRoute) -> Void
    private let listColumn: () -> ListColumn

    init(
        account: Account?,
        navigationPath: Binding<[Route]>,
        detailPath: Binding<[ReaderSplitThreadRoute]>,
        showsSearch: Binding<Bool> = .constant(false),
        openThreadInDetail: @escaping (ReaderSplitThreadRoute) -> Void,
        openThreadInCompact: @escaping (ReaderSplitThreadRoute) -> Void,
        @ViewBuilder listColumn: @escaping () -> ListColumn
    ) {
        self.account = account
        _navigationPath = navigationPath
        _detailPath = detailPath
        _showsSearch = showsSearch
        self.openThreadInDetail = openThreadInDetail
        self.openThreadInCompact = openThreadInCompact
        self.listColumn = listColumn
    }

    private var isSplit: Bool { readerLayoutClass == .regular }

    var body: some View {
        if #available(iOS 17.0, *) {
            GeometryReader { geometry in
                adaptiveNavigation(width: geometry.size.width)
            }
        } else if isSplit {
            GeometryReader { geometry in
                legacySplitNavigation(width: geometry.size.width)
            }
        } else {
            listStack
                .environment(\.readerSplitOpenThread, ReaderSplitOpenThreadAction(open: openThreadInCompact))
        }
    }

    @available(iOS 17.0, *)
    private var preferredColumn: Binding<NavigationSplitViewColumn> {
        Binding(
            get: { detailPath.isEmpty && !showsSearch ? .sidebar : .detail },
            set: { column in
                guard column == .sidebar, !isSplit else { return }
                showsSearch = false
                detailPath = []
            }
        )
    }

    @available(iOS 17.0, *)
    private func adaptiveNavigation(width: CGFloat) -> some View {
        let minimum = ReaderSplitColumnWidthPolicy.minimumListWidth
        let preferred = ReaderSplitColumnWidthPolicy.preferredWidth(containerWidth: width)
        return NavigationSplitView(columnVisibility: .constant(.doubleColumn), preferredCompactColumn: preferredColumn) {
            sidebar
                .toolbar(removing: .sidebarToggle)
                .navigationSplitViewColumnWidth(
                    min: minimum,
                    ideal: max(minimum, preferred),
                    max: ReaderSplitColumnWidthPolicy.maximumWidth(containerWidth: width)
                )
        } detail: {
            NavigationStack {
                adaptiveDetail
                    .toolbar {
                        if isSplit && (showsSearch || !detailPath.isEmpty) {
                            ToolbarItem(placement: .topBarLeading) {
                                Button {
                                    if showsSearch { showsSearch = false } else { detailPath = [] }
                                } label: {
                                    Label("关闭详情", systemImage: "xmark")
                                }
                                .accessibilityIdentifier("reader-close-detail")
                            }
                        }
                    }
            }
        }
        .navigationSplitViewStyle(.balanced)
        // A tall inner display can be regular yet too narrow for two columns.
        // Leave the enclosing tab bar and the other tabs' traits untouched.
        .environment(\.horizontalSizeClass, readerLayoutClass)
    }

    @ViewBuilder
    private var adaptiveDetail: some View {
        if let route = detailPath.last {
            threadDestination(route)
                .navigationDestination(isPresented: $showsSearch) { globalSearch }
        } else if showsSearch {
            globalSearch
        } else {
            ReaderSplitDetailPlaceholder()
        }
    }

    private var globalSearch: some View {
        SearchResultsView(account: account, scope: .global, initialKeyword: "")
    }

    private func threadDestination(_ route: ReaderSplitThreadRoute) -> some View {
        ThreadDetailView(
            account: account,
            threadID: route.threadID,
            forumID: route.forumID,
            initialPostID: route.initialPostID,
            initialDestination: route.initialDestination,
            ownThreadDeletionTarget: route.ownThreadDeletionTarget,
            mainPostFallback: route.mainPostFallback
        )
        .id(route)
    }

    private func legacySplitNavigation(width: CGFloat) -> some View {
        NavigationSplitView(columnVisibility: .constant(.doubleColumn)) {
            sidebar
                .navigationSplitViewColumnWidth(ReaderSplitColumnWidthPolicy.preferredWidth(containerWidth: width))
        } detail: {
            NavigationStack(path: $detailPath) {
                ReaderSplitDetailPlaceholder()
                    .navigationDestination(isPresented: $showsSearch) { globalSearch }
                    .navigationDestination(for: ReaderSplitThreadRoute.self, destination: threadDestination)
            }
        }
        .navigationSplitViewStyle(.balanced)
    }

    private var sidebar: some View {
        listStack
            .environment(\.isReaderSplitListColumn, isSplit)
            .environment(\.readerSelectedThreadID, isSplit && !showsSearch ? detailPath.last?.threadID : nil)
            .environment(\.readerSplitOpenThread, ReaderSplitOpenThreadAction(open: openThreadInDetail))
    }

    private var listStack: some View {
        NavigationStack(path: $navigationPath) {
            listColumn()
        }
    }
}
