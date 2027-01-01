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
    /// A 楼中楼 reply to open at its parent floor. It is not a floor itself, so
    /// the floor that holds it is resolved after the first page lands.
    let initialSubpostID: UInt64?
    let initialDestination: ThreadDetailInitialDestination?
    let ownThreadDeletionTarget: OwnThreadDeletionTarget?
    let mainPostFallback: ThreadMainPostFallback?

    init(
        threadID: Int64,
        forumID: Int64?,
        initialPostID: UInt64? = nil,
        initialSubpostID: UInt64? = nil,
        initialDestination: ThreadDetailInitialDestination? = nil,
        ownThreadDeletionTarget: OwnThreadDeletionTarget? = nil,
        mainPostFallback: ThreadMainPostFallback? = nil
    ) {
        self.threadID = threadID
        self.forumID = forumID
        self.initialPostID = initialPostID
        self.initialSubpostID = initialSubpostID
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

// Use one typed path inside the reader. Mixing an unbound detail stack
// with per-screen presentation flags can pop two levels on a back swipe
// and causes repeated layout work on older versions of SwiftUI.
enum ReaderPage: Hashable {
    case thread(ReaderSplitThreadRoute)
    case user(UserSummary, sourceThreadID: Int64?)
    case forum(ForumHubRoute)
    case search(forum: ForumHubRoute?, keyword: String)

    static let globalSearch = Self.search(forum: nil, keyword: "")
}

struct ReaderDetailState: Equatable {
    private(set) var root: ReaderPage?
    var path: [ReaderPage] = []

    init(thread: ReaderSplitThreadRoute? = nil, showsSearch: Bool = false) {
        root = thread.map(ReaderPage.thread)
        if showsSearch { showSearch() }
    }

    var selectedThread: ReaderSplitThreadRoute? {
        guard case let .thread(thread) = root else { return nil }
        return thread
    }

    var showsGlobalSearch: Bool {
        root == .globalSearch || path.contains(.globalSearch)
    }

    mutating func showSearch() {
        if root == nil || root == .globalSearch {
            root = .globalSearch
            path = []
        } else if let search = path.firstIndex(of: .globalSearch) {
            path = Array(path.prefix(through: search))
        } else {
            path.append(.globalSearch)
        }
    }

    mutating func returnToSource(from page: ReaderPage) {
        guard path.last == page else { return }
        path.removeLast()
    }
}

/// The sidebar hosts the tab's list and its nested navigation. Keep the
/// selected thread and search in the same detail hierarchy through each
/// resize so the system can move the live view between displays.
struct ReaderSplitLayout<Route: Hashable, ListColumn: View>: View {
    @Environment(\.readerLayoutClass) private var readerLayoutClass

    let account: Account?
    @Binding private var navigationPath: [Route]
    @Binding private var detail: ReaderDetailState
    private let openThreadInDetail: (ReaderSplitThreadRoute) -> Void
    private let openThreadInCompact: (ReaderSplitThreadRoute) -> Void
    private let listColumn: () -> ListColumn

    init(
        account: Account?,
        navigationPath: Binding<[Route]>,
        detail: Binding<ReaderDetailState>,
        openThreadInDetail: @escaping (ReaderSplitThreadRoute) -> Void,
        openThreadInCompact: @escaping (ReaderSplitThreadRoute) -> Void,
        @ViewBuilder listColumn: @escaping () -> ListColumn
    ) {
        self.account = account
        _navigationPath = navigationPath
        _detail = detail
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
            get: { detail.root == nil ? .sidebar : .detail },
            set: { column in
                guard column == .sidebar, !isSplit, detail.path.isEmpty else { return }
                detail = ReaderDetailState()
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
            detailStack
        }
        .navigationSplitViewStyle(.balanced)
        // A tall inner display can be regular yet too narrow for two columns.
        // Leave the enclosing tab bar and the other tabs' traits untouched.
        .environment(\.horizontalSizeClass, readerLayoutClass)
    }

    private var detailStack: some View {
        // The split controller updates its column and stack bindings during
        // the same pop. Read the current selection when the path is written.
        NavigationStack(path: Binding(
            get: { detail.path },
            set: { detail.path = $0 }
        )) {
            Group {
                if let root = detail.root {
                    page(root)
                } else {
                    ReaderSplitDetailPlaceholder()
                }
            }
            .navigationDestination(for: ReaderPage.self, destination: page)
            .toolbar {
                if isSplit && detail.root != nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            detail = ReaderDetailState()
                        } label: {
                            Label("关闭详情", systemImage: "xmark")
                        }
                        .accessibilityIdentifier("reader-close-detail")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func page(_ route: ReaderPage) -> some View {
        switch route {
        case let .thread(thread):
            ThreadDetailView(
                account: account,
                threadID: thread.threadID,
                forumID: thread.forumID,
                initialPostID: thread.initialPostID,
                initialSubpostID: thread.initialSubpostID,
                initialDestination: thread.initialDestination,
                ownThreadDeletionTarget: thread.ownThreadDeletionTarget,
                mainPostFallback: thread.mainPostFallback,
                openSearchInParent: { openSearch($0) },
                openUserInParent: { detail.path.append(.user($0, sourceThreadID: thread.threadID)) },
                openForumInParent: openForum
            )
            .id(thread)
        case let .user(user, sourceThreadID):
            UserProfileView(
                account: account,
                user: user,
                sourceThreadID: sourceThreadID,
                onReturnToSourceThread: { detail.returnToSource(from: route) },
                openThreadInParent: openThread,
                openForumInParent: openForum
            )
        case let .forum(forum):
            ForumThreadsView(
                account: account,
                forum: forum.forum,
                openThreadInParent: openThread,
                openSearchInParent: { openSearch($0.scope, keyword: $0.keyword) },
                openUserInParent: { detail.path.append(.user($0, sourceThreadID: nil)) }
            )
        case let .search(forum, keyword):
            SearchResultsView(
                account: account,
                scope: forum.map { .forum($0.forum) } ?? .global,
                initialKeyword: keyword,
                openThreadInParent: {
                    openThread(ReaderSplitThreadRoute(
                        threadID: $0.threadID, forumID: $0.forumID, initialPostID: $0.postID
                    ))
                },
                openForumInParent: openForum,
                openUserInParent: { detail.path.append(.user($0, sourceThreadID: nil)) }
            )
        }
    }

    private func openThread(_ route: ReaderSplitThreadRoute) {
        detail.path.append(.thread(route))
    }

    private func openForum(_ forum: Forum) {
        RecentForumStore.shared.save(forum)
        detail.path.append(.forum(ForumHubRoute(forum: forum)))
    }

    private func openSearch(_ scope: SearchScope, keyword: String = "") {
        switch scope {
        case .global:
            detail.path.append(.search(forum: nil, keyword: keyword))
        case let .forum(forum):
            detail.path.append(.search(forum: ForumHubRoute(forum: forum), keyword: keyword))
        }
    }

    private func legacySplitNavigation(width: CGFloat) -> some View {
        NavigationSplitView(columnVisibility: .constant(.doubleColumn)) {
            sidebar
                .navigationSplitViewColumnWidth(ReaderSplitColumnWidthPolicy.preferredWidth(containerWidth: width))
        } detail: {
            detailStack
        }
        .navigationSplitViewStyle(.balanced)
    }

    private var sidebar: some View {
        listStack
            .environment(\.isReaderSplitListColumn, isSplit)
            .environment(\.readerSelectedThreadID, isSplit && !detail.showsGlobalSearch ? detail.selectedThread?.threadID : nil)
            .environment(\.readerSplitOpenThread, ReaderSplitOpenThreadAction(open: openThreadInDetail))
    }

    private var listStack: some View {
        NavigationStack(path: $navigationPath) {
            listColumn()
        }
    }
}
