import XCTest
import UIKit
@testable import TiebaPure

final class HomeNavigationTests: XCTestCase {
    @available(iOS 18.0, *)
    @MainActor
    func testTabReselectOnlyConsumesTheAlreadySelectedHomeTab() {
        let controller = UITabBarController()
        let home = UITab(title: "首页", image: nil, identifier: "home") { _ in UIViewController() }
        let forums = UITab(title: "进吧", image: nil, identifier: "forums") { _ in UIViewController() }
        controller.tabs = [home, forums]
        controller.selectedTab = home
        let native = RecordingTabDelegate()
        controller.delegate = native
        var reselects = 0
        let observer = TabSelectionObserver.Coordinator { reselects += 1 }
        observer.attach(to: controller)

        // Exercise the optional Objective-C entry point invoked by UIKit.
        XCTAssertEqual(controller.delegate?.tabBarController?(controller, shouldSelectTab: home), false)
        XCTAssertEqual(reselects, 1)
        XCTAssertEqual(native.selectionCount, 0)
        XCTAssertTrue(controller.selectedTab === home)

        XCTAssertEqual(controller.delegate?.tabBarController?(controller, shouldSelectTab: forums), true)
        controller.selectedTab = forums
        XCTAssertEqual(controller.delegate?.tabBarController?(controller, shouldSelectTab: forums), true)
        native.permitsSelection = false
        XCTAssertEqual(controller.delegate?.tabBarController?(controller, shouldSelectTab: home), false)
        XCTAssertEqual(native.selectionCount, 3)
        XCTAssertEqual(reselects, 1)

        observer.detach()
        XCTAssertTrue(controller.delegate === native)
    }

    @MainActor
    func testHomeReselectIsHandledBeforeNativeNavigationCanChange() {
        let tabBar = UITabBarController()
        let home = UIViewController()
        let forums = UIViewController()
        tabBar.viewControllers = [home, forums]
        tabBar.selectedViewController = home
        let nativeDelegate = RecordingTabDelegate()
        tabBar.delegate = nativeDelegate
        var reselectCount = 0
        let observer = TabSelectionObserver.Coordinator { reselectCount += 1 }
        observer.attach(to: tabBar)

        XCTAssertFalse(observer.tabBarController(tabBar, shouldSelect: home))
        XCTAssertEqual(reselectCount, 1, "Handle the tap synchronously before navigation changes")
        XCTAssertEqual(nativeDelegate.selectionCount, 0, "Native reselection must not also pop or scroll")
        XCTAssertTrue(tabBar.selectedViewController === home)
    }

    @MainActor
    func testSwitchingTabsPreservesNativeSelectionAndVeto() {
        let tabBar = UITabBarController()
        let home = UIViewController()
        let forums = UIViewController()
        tabBar.viewControllers = [home, forums]
        tabBar.selectedViewController = forums
        let nativeDelegate = RecordingTabDelegate()
        tabBar.delegate = nativeDelegate
        var reselectCount = 0
        let observer = TabSelectionObserver.Coordinator { reselectCount += 1 }
        observer.attach(to: tabBar)

        XCTAssertTrue(observer.tabBarController(tabBar, shouldSelect: home))
        nativeDelegate.permitsSelection = false
        XCTAssertFalse(observer.tabBarController(tabBar, shouldSelect: home))
        XCTAssertEqual(nativeDelegate.selectionCount, 2)
        XCTAssertEqual(reselectCount, 0, "Returning from another tab must not refresh Home")
        observer.tabBarController(tabBar, didSelect: home)
        XCTAssertTrue(nativeDelegate.lastSelectedController === home)
        observer.detach()
        XCTAssertTrue(tabBar.delegate === nativeDelegate)
    }

    func testReaderSearchRetainsTheThreadAndOnlyUnwindsItsOwnResults() {
        let thread = ReaderSplitThreadRoute(threadID: 101, forumID: 7, initialPostID: 9)
        var state = ReaderDetailState(thread: thread)
        let user = ReaderPage.user(
            UserSummary(id: 8, name: "name", displayName: "Name", portrait: ""),
            sourceThreadID: 101
        )
        state.path.append(user)
        state.showSearch()
        state.path.append(.thread(ReaderSplitThreadRoute(threadID: 102, forumID: 7)))
        state.showSearch()
        XCTAssertEqual(state.path, [user, .globalSearch])
        XCTAssertTrue(state.showsGlobalSearch)
        state.returnToSource(from: user)
        XCTAssertEqual(state.path, [user, .globalSearch], "An inactive route cannot pop a newer one")
        state.path.removeLast()
        state.returnToSource(from: user)
        XCTAssertTrue(state.path.isEmpty)
        XCTAssertEqual(state.selectedThread, thread)
        XCTAssertFalse(state.showsGlobalSearch)
    }

    func testSearchAloneIsARealRootAndNewSidebarSelectionStartsAtItsOwnRoot() {
        var state = ReaderDetailState(showsSearch: true)
        XCTAssertEqual(state.root, .globalSearch)
        XCTAssertNil(state.selectedThread)
        state.path.append(.thread(ReaderSplitThreadRoute(threadID: 103, forumID: nil)))
        state.showSearch()
        XCTAssertTrue(state.path.isEmpty)
        XCTAssertEqual(state.root, .globalSearch)

        let thread = ReaderSplitThreadRoute(threadID: 104, forumID: nil)
        state = ReaderDetailState(thread: thread, showsSearch: true)
        XCTAssertEqual(state.root, .thread(thread))
        XCTAssertEqual(state.path, [.globalSearch])
        state = ReaderDetailState(thread: thread)
        XCTAssertFalse(state.showsGlobalSearch)
        XCTAssertTrue(state.path.isEmpty)
    }

    func testSearchMovesBetweenColumnsWithoutLosingTheUnderlyingThread() {
        let thread = ReaderSplitThreadRoute(threadID: 101, forumID: 7)
        let compact = HomeSplitDetailBridgePolicy.state(
            changingTo: .compact,
            navigationPath: [],
            splitDetail: thread,
            showsSplitSearch: true
        )
        XCTAssertEqual(compact.navigationPath, [.thread(thread), .globalSearch])
        XCTAssertFalse(compact.showsSplitSearch)
        XCTAssertNil(compact.splitDetail)

        let regular = HomeSplitDetailBridgePolicy.state(
            changingTo: .regular,
            navigationPath: compact.navigationPath,
            splitDetail: compact.splitDetail,
            showsSplitSearch: compact.showsSplitSearch
        )
        XCTAssertEqual(regular.navigationPath, [])
        XCTAssertTrue(regular.showsSplitSearch)
        XCTAssertEqual(regular.splitDetail, thread)
    }

    func testRepeatedLayoutUpdatesDoNotStackAnotherSearch() {
        let compact = HomeSplitDetailBridgePolicy.state(
            changingTo: .compact, navigationPath: [.globalSearch], splitDetail: nil
        )
        XCTAssertEqual(compact.navigationPath, [.globalSearch])
        XCTAssertFalse(compact.showsSplitSearch)
        XCTAssertEqual(HomeNavigationPathPolicy.removingCurrent(.globalSearch, from: compact.navigationPath), [])
    }

    func testBackFromForumThreadKeepsForumAsCurrentRoute() {
        let threadA = ReaderSplitThreadRoute(threadID: 101, forumID: 7)
        let threadB = ReaderSplitThreadRoute(threadID: 202, forumID: 7)
        let forum = Forum(
            id: 7,
            name: "test",
            displayName: "test forum",
            avatarURL: nil,
            memberCount: 0,
            threadCount: 0
        )

        var path: [HomeNavigationRoute] = [.thread(threadA)]
        path = HomeNavigationPathPolicy.pushing(.fromForum(forum), onto: path)
        path = HomeNavigationPathPolicy.pushing(.thread(threadB), onto: path)

        path = HomeNavigationPathPolicy.removingCurrent(.thread(threadB), from: path)

        XCTAssertEqual(path, [.thread(threadA), .fromForum(forum)])
    }

    func testStaleRouteRemovalDoesNotPopAnotherLayer() {
        let threadA = ReaderSplitThreadRoute(threadID: 101, forumID: 7)
        let threadB = ReaderSplitThreadRoute(threadID: 202, forumID: 7)
        let path: [HomeNavigationRoute] = [.thread(threadA), .thread(threadB)]

        XCTAssertEqual(
            HomeNavigationPathPolicy.removingCurrent(.thread(threadA), from: path),
            path
        )
    }

    func testUserOpenedFromThreadIsOwnedByTheSameTypedPath() {
        let thread = ReaderSplitThreadRoute(threadID: 101, forumID: 7)
        let user = UserSummary(
            id: 9,
            name: "user",
            displayName: "User",
            portrait: ""
        )
        var path: [HomeNavigationRoute] = [.thread(thread)]

        path = HomeNavigationPathPolicy.pushing(
            .user(user: user, sourceThreadID: thread.threadID),
            onto: path
        )

        XCTAssertEqual(
            HomeNavigationPathPolicy.removingCurrent(path.last!, from: path),
            [.thread(thread)]
        )
    }

    func testInheritedReaderHandlerDoesNotEscapeCompactLocalStack() {
        XCTAssertEqual(
            ForumThreadsOpenRoutingPolicy.destination(
                hasExplicitParentHandler: false,
                hasReaderSplitHandler: true,
                isReaderSplitListColumn: false
            ),
            .localStack
        )
        XCTAssertEqual(
            ForumThreadsOpenRoutingPolicy.destination(
                hasExplicitParentHandler: true,
                hasReaderSplitHandler: true,
                isReaderSplitListColumn: false
            ),
            .parentReader
        )
        XCTAssertEqual(
            ForumThreadsOpenRoutingPolicy.destination(
                hasExplicitParentHandler: false,
                hasReaderSplitHandler: true,
                isReaderSplitListColumn: true
            ),
            .parentReader
        )
    }
}

@MainActor
private final class RecordingTabDelegate: NSObject, UITabBarControllerDelegate {
    var permitsSelection = true
    var selectionCount = 0
    var lastSelectedController: UIViewController?

    @available(iOS 18.0, *)
    func tabBarController(_ controller: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
        selectionCount += 1
        return permitsSelection
    }

    func tabBarController(_ tabBarController: UITabBarController, shouldSelect viewController: UIViewController) -> Bool {
        selectionCount += 1
        return permitsSelection
    }

    func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
        lastSelectedController = viewController
    }
}
