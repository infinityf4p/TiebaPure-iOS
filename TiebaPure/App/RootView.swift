import SwiftUI
import UIKit

struct RootView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @Environment(\.scenePhase) private var scenePhase
    @State private var account: Account?
    @State private var lastScenePhase: ScenePhase = .inactive
    @State private var didLoadAccount = false
    @State private var externalRoute: ExternalRoute?
    @State private var accountTransitionTask: Task<Void, Never>?
    @State private var accountTransitionGeneration = 0
    @State private var expiringSession: AccountSessionIdentity?
    @State private var sessionExpirationTask: Task<Void, Never>?
    @State private var sessionExpirationNotice: SessionExpirationNotice?

    var body: some View {
        Group {
            if didLoadAccount == false {
                ProgressView()
                    .controlSize(.large)
            } else {
                MainTabView(account: account)
            }
        }
        .task {
            let generation = accountTransitionGeneration
            let loadedAccount = try? await environment.accountStore.load()
            guard generation == accountTransitionGeneration else { return }
            await updateAccount(loadedAccount, generation: generation)
            guard generation == accountTransitionGeneration else { return }
            didLoadAccount = true
            await signAutomaticallyIfNeeded()
        }
        .onChange(of: scenePhase) { newPhase in
            let previousPhase = lastScenePhase
            lastScenePhase = newPhase
            // "First open of the day" also covers returning from the
            // background: the store's own per-day stamp keeps it to one run.
            guard previousPhase == .background, newPhase == .active else { return }
            Task { await signAutomaticallyIfNeeded() }
        }
        .onReceive(environment.accountStore.accountDidChange) { newAccount in
            accountTransitionGeneration &+= 1
            let generation = accountTransitionGeneration
            accountTransitionTask?.cancel()
            accountTransitionTask = Task { @MainActor in
                await updateAccount(newAccount, generation: generation)
                guard Task.isCancelled == false,
                      generation == accountTransitionGeneration else { return }
                didLoadAccount = true
                await signAutomaticallyIfNeeded()
            }
        }
        .onReceive(environment.sessionExpirationMonitor.expiredSessions) { session in
            handleSessionExpiration(session)
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIApplication.didReceiveMemoryWarningNotification
        )) { _ in
            InlineContentTextMeasurementCache.drain()
            InlineContentTextViewPool.drain()
            Task {
                await TiebaImagePipeline.shared.releaseDecodedImageCache()
            }
        }
        .onOpenURL { url in
            guard let route = ExternalRoute.parse(url) else { return }
            externalRoute = route
        }
        .fullScreenCover(item: $externalRoute) { route in
            ExternalRouteView(account: account, route: route) {
                externalRoute = nil
            }
        }
        .alert(item: $sessionExpirationNotice) { notice in
            Alert(
                title: Text(notice.title),
                message: Text(notice.message),
                dismissButton: .default(Text("知道了"))
            )
        }
    }

    private func signAutomaticallyIfNeeded() async {
        await environment.forumSignCoordinator.signAutomaticallyIfNeeded(account: account)
    }

    @MainActor
    private func handleSessionExpiration(_ session: AccountSessionIdentity) {
        guard SessionExpirationHandlingPolicy.shouldHandle(
            reportedSession: session,
            currentAccount: account,
            expiringSession: expiringSession
        ) else { return }

        expiringSession = session
        sessionExpirationNotice = .expired()
        sessionExpirationTask = Task { @MainActor in
            do {
                try await environment.logoutCoordinator.logOut()
            } catch is CancellationError {
                if account?.sessionIdentity == session {
                    expiringSession = nil
                }
            } catch {
                if account?.sessionIdentity == session {
                    expiringSession = nil
                    sessionExpirationNotice = .logoutFailed(
                        reason: ReaderErrorMessage.message(for: error)
                    )
                }
            }
            sessionExpirationTask = nil
        }
    }

    @MainActor
    private func updateAccount(_ newAccount: Account?, generation: Int) async {
        let previousAccount = account
        let invalidatedAccountID = AccountTransitionPolicy.invalidatedAccountID(
            previous: previousAccount,
            next: newAccount
        )
        let invalidatedSession = AccountTransitionPolicy.invalidatedSession(
            previous: previousAccount,
            next: newAccount
        )
        if let invalidatedSession {
            environment.socialMutationCoordinator.establishInvalidationBarrier(
                session: invalidatedSession
            )
            environment.forumSignCoordinator.establishInvalidationBarrier(
                session: invalidatedSession
            )
        }
        if let invalidatedAccountID {
            environment.contentSubmissionCoordinator.establishInvalidationBarrier(
                accountID: invalidatedAccountID
            )
        }
        var socialDrain: Task<Void, Never>?
        if let invalidatedSession {
            socialDrain = Task { @MainActor in
                await environment.socialMutationCoordinator.drainInvalidatedOperations(
                    session: invalidatedSession
                )
            }
        }
        var contentDrain: Task<Void, Never>?
        if let invalidatedAccountID {
            contentDrain = Task { @MainActor in
                await environment.contentSubmissionCoordinator.drainInvalidatedOperations(
                    accountID: invalidatedAccountID
                )
            }
        }
        var forumSignDrain: Task<Void, Never>?
        if let invalidatedSession {
            forumSignDrain = Task { @MainActor in
                await environment.forumSignCoordinator.drainInvalidatedOperations(
                    session: invalidatedSession
                )
            }
        }
        if let socialDrain {
            await socialDrain.value
        }
        if let contentDrain {
            await contentDrain.value
        }
        if let forumSignDrain {
            await forumSignDrain.value
        }
        defer {
            if let invalidatedAccountID {
                environment.contentSubmissionCoordinator.endInvalidation(
                    accountID: invalidatedAccountID
                )
            }
            if let invalidatedSession {
                environment.forumSignCoordinator.endInvalidation(
                    session: invalidatedSession
                )
                environment.socialMutationCoordinator.endInvalidation(
                    session: invalidatedSession
                )
            }
        }

        if let previousAccount, invalidatedSession != nil {
            environment.socialRelationshipState.reset(accountID: previousAccount.id)
        }
        guard Task.isCancelled == false,
              generation == accountTransitionGeneration else { return }
        account = newAccount
        if newAccount?.sessionIdentity != expiringSession {
            expiringSession = nil
        }
        if AccountTransitionPolicy.shouldReleaseGlobalInvalidation(
            previous: previousAccount,
            next: newAccount
        ) {
            // A successful logout deliberately leaves the global submission
            // barrier active. Release it only after the replacement account is
            // the session visible to the application.
            environment.contentSubmissionCoordinator.endInvalidation()
            environment.socialMutationCoordinator.endInvalidation()
            environment.forumSignCoordinator.endInvalidation()
        }
    }
}

private struct SessionExpirationNotice: Identifiable {
    let id = UUID()
    let title: String
    let message: String

    static func expired() -> SessionExpirationNotice {
        SessionExpirationNotice(
            title: "登录已失效",
            message: "当前账号的登录状态已失效，应用将退出该账号，请重新登录。"
        )
    }

    static func logoutFailed(reason: String) -> SessionExpirationNotice {
        SessionExpirationNotice(
            title: "自动退出失败",
            message: "登录状态已失效，但未能清理本机账号数据。\(reason)"
        )
    }
}

enum AccountTransitionPolicy {
    static func invalidatedSession(
        previous: Account?,
        next: Account?
    ) -> AccountSessionIdentity? {
        guard let previous else { return nil }
        guard next?.sessionIdentity == previous.sessionIdentity else {
            return previous.sessionIdentity
        }
        return nil
    }

    static func invalidatedAccountID(previous: Account?, next: Account?) -> String? {
        invalidatedSession(previous: previous, next: next)?.accountID
    }

    static func shouldReleaseGlobalInvalidation(previous: Account?, next: Account?) -> Bool {
        previous == nil && next != nil
    }
}

/// Container for externally opened destinations. A cover with its own stack
/// keeps deep links independent of whichever tab and stack the user was in.
struct ExternalRouteView: View {
    let account: Account?
    let route: ExternalRoute
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            Group {
                switch route {
                case let .thread(id, postID):
                    ThreadDetailView(account: account, threadID: id, initialPostID: postID)
                case let .forum(name):
                    ForumThreadsView(account: account, forum: Forum(
                        id: 0,
                        name: name,
                        displayName: name.hasSuffix("吧") ? name : "\(name)吧",
                        avatarURL: nil,
                        memberCount: 0,
                        threadCount: 0
                    ))
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭", action: onClose)
                        .accessibilityIdentifier("external-route-close")
                }
            }
        }
    }
}

@MainActor
func qaHomeEvent(_ event: String) {
    guard ProcessInfo.processInfo.arguments.contains("UITEST_USE_FIXTURES") else { return }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("tiebapure-qa-tabs.txt")
    let line = "\(ProcessInfo.processInfo.processIdentifier) \(event)\n"
    if let file = try? FileHandle(forWritingTo: url) {
        defer { try? file.close() }
        _ = try? file.seekToEnd()
        try? file.write(contentsOf: Data(line.utf8))
    } else {
        try? Data(line.utf8).write(to: url)
    }
}

private struct MainTabView: View {
    let account: Account?
    @State private var selectedTab: RootTab = .home
    @State private var homeRefreshToken = 0
    @State private var hasRoomForPhoneSplit = false
    private let isPhone = UIDevice.current.userInterfaceIdiom == .phone

    var body: some View {
        Group {
            if #available(iOS 18.0, *) {
                modernTabView
            } else {
                legacyTabView
            }
        }
        .environment(\.readerSingleColumn, isPhone && !hasRoomForPhoneSplit)
        .background {
            if isPhone {
                Color.clear
                    .onGeometryChange(for: Bool.self) { proxy in
                        ReaderSplitColumnWidthPolicy.supportsPhoneSplit(in: proxy.size)
                    } action: { hasRoomForPhoneSplit = $0 }
                    .ignoresSafeArea(.keyboard, edges: .bottom)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .background(
            TabSelectionObserver {
                qaHomeEvent("Root refresh token, selected \(selectedTab)")
                homeRefreshToken += 1
            }
        )
    }

    @available(iOS 18.0, *)
    private var modernTabView: some View {
        TabView(selection: tabSelection) {
            Tab("首页", systemImage: "house", value: RootTab.home) {
                HomeView(account: account, refreshToken: homeRefreshToken)
            }

            Tab("进吧", systemImage: "square.grid.2x2", value: RootTab.forums) {
                ForumHubView(account: account)
            }

            Tab("我的", systemImage: "person.circle", value: RootTab.me) {
                MeView(account: account)
            }
        }
    }

    private var legacyTabView: some View {
        TabView(selection: tabSelection) {
            HomeView(account: account, refreshToken: homeRefreshToken)
                .tabItem {
                    Label("首页", systemImage: "house")
                }
                .tag(RootTab.home)

            ForumHubView(account: account)
                .tabItem {
                    Label("进吧", systemImage: "square.grid.2x2")
                }
                .tag(RootTab.forums)

            MeView(account: account)
                .tabItem {
                    Label("我的", systemImage: "person.circle")
                }
                .tag(RootTab.me)
        }
    }

    private var tabSelection: Binding<RootTab> {
        Binding(
            get: { selectedTab },
            set: { newValue in
                qaHomeEvent("Binding old=\(selectedTab) new=\(newValue)")
                selectedTab = newValue
            }
        )
    }
}

enum RootTab: Hashable {
    case home
    case forums
    case me
}

struct TabSelectionObserver: UIViewControllerRepresentable {
    let onReselectHome: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onReselectHome: onReselectHome)
    }

    func makeUIViewController(context: Context) -> Controller {
        Controller(coordinator: context.coordinator)
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        context.coordinator.onReselectHome = onReselectHome
        controller.coordinator = context.coordinator
        controller.isObservationActive = true
        controller.attachToTabBarController()
    }

    static func dismantleUIViewController(_ controller: Controller, coordinator: Coordinator) {
        controller.isObservationActive = false
        coordinator.detach()
    }

    final class Controller: UIViewController {
        var coordinator: Coordinator
        var isObservationActive = true

        init(coordinator: Coordinator) {
            self.coordinator = coordinator
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            attachToTabBarController()
        }

        func attachToTabBarController() {
            guard isObservationActive else { return }
            var visited = Set<ObjectIdentifier>()
            guard let tabBarController = tabBarController ?? findTabBarController(
                from: view.window?.rootViewController,
                visited: &visited
            ) else {
                return
            }
            qaHomeEvent("Controller found \(type(of: tabBarController))")
            coordinator.attach(to: tabBarController)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isObservationActive else { return }
                var currentVisited = Set<ObjectIdentifier>()
                guard let currentController = self.tabBarController ?? self.findTabBarController(
                    from: self.view.window?.rootViewController,
                    visited: &currentVisited
                ) else {
                    return
                }
                self.coordinator.attach(to: currentController)
            }
        }

        private func findTabBarController(
            from controller: UIViewController?,
            visited: inout Set<ObjectIdentifier>
        ) -> UITabBarController? {
            guard let controller else { return nil }
            guard visited.insert(ObjectIdentifier(controller)).inserted else { return nil }
            if let tabBarController = controller as? UITabBarController {
                return tabBarController
            }
            if let found = findTabBarController(from: controller.presentedViewController, visited: &visited) {
                return found
            }
            for child in controller.children {
                if let found = findTabBarController(from: child, visited: &visited) {
                    return found
                }
            }
            return nil
        }
    }

    final class Coordinator: NSObject, UITabBarControllerDelegate {
        var onReselectHome: () -> Void
        private weak var observedController: UITabBarController?
        private weak var previousDelegate: UITabBarControllerDelegate?

        init(onReselectHome: @escaping () -> Void) {
            self.onReselectHome = onReselectHome
        }

        func attach(to tabBarController: UITabBarController) {
            guard observedController !== tabBarController || tabBarController.delegate !== self else {
                return
            }
            detach()
            qaHomeEvent("Attaching, count=\(tabBarController.viewControllers?.count ?? -1), selected=\(tabBarController.selectedIndex), owner=\(String(describing: tabBarController.delegate.map { type(of: $0) }))")
            previousDelegate = tabBarController.delegate
            observedController = tabBarController
            tabBarController.delegate = self
        }

        func detach() {
            if let observedController, observedController.delegate === self {
                observedController.delegate = previousDelegate
            }
            observedController = nil
            previousDelegate = nil
        }

        func tabBarController(
            _ tabBarController: UITabBarController,
            shouldSelect viewController: UIViewController
        ) -> Bool {
            qaHomeEvent("Should select first=\(tabBarController.viewControllers?.first === viewController) repeated=\(tabBarController.selectedViewController === viewController) index=\(tabBarController.selectedIndex)")
            if tabBarController.selectedViewController === viewController,
               tabBarController.viewControllers?.first === viewController {
                // Home owns both returning to its root and refreshing. Letting
                // UIKit reselect first can pop the navigation path before the
                // SwiftUI callback decides which action the user requested.
                onReselectHome()
                return false
            }
            return previousDelegate?.tabBarController?(
                tabBarController,
                shouldSelect: viewController
            ) ?? true
        }

        func tabBarController(
            _ tabBarController: UITabBarController,
            didSelect viewController: UIViewController
        ) {
            qaHomeEvent("didSelect viewController")
            previousDelegate?.tabBarController?(tabBarController, didSelect: viewController)
        }

        override func responds(to aSelector: Selector!) -> Bool {
            if Thread.isMainThread, NSStringFromSelector(aSelector).lowercased().contains("select") {
                MainActor.assumeIsolated { qaHomeEvent("responds \(NSStringFromSelector(aSelector))") }
            }
            if super.responds(to: aSelector) { return true }
            guard Thread.isMainThread else { return false }
            return MainActor.assumeIsolated { previousDelegate?.responds(to: aSelector) == true }
        }

        override func forwardingTarget(for aSelector: Selector!) -> Any? {
            if Thread.isMainThread, let delegate = MainActor.assumeIsolated({ previousDelegate }),
               delegate.responds(to: aSelector) {
                MainActor.assumeIsolated { qaHomeEvent("forward \(NSStringFromSelector(aSelector))") }
                return delegate
            }
            return super.forwardingTarget(for: aSelector)
        }
    }
}

enum RootTabHitTester {
    static func tab(at point: CGPoint, itemFrames: [CGRect]) -> RootTab? {
        guard let index = itemFrames.firstIndex(where: { $0.contains(point) }) else { return nil }
        return RootTab(tabIndex: index)
    }
}

extension RootTab {
    init?(tabIndex: Int) {
        switch tabIndex {
        case 0:
            self = .home
        case 1:
            self = .forums
        case 2:
            self = .me
        default:
            return nil
        }
    }
}
