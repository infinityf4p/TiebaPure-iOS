import XCTest
import UIKit

@MainActor
final class TiebaPureUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    func testLaunchShowsHomeWithoutLoginAndRootTabs() {
        let app = launchApp()

        XCTAssertTrue(
            app.navigationBars["首页"].waitForExistence(timeout: 20)
                || rootTab("首页", in: app).exists
        )
        XCTAssertTrue(rootTab("首页", in: app).exists)
        XCTAssertTrue(rootTab("进吧", in: app).exists)
        XCTAssertTrue(rootTab("我的", in: app).exists)
        XCTAssertTrue(threadRows(in: app).firstMatch.waitForExistence(timeout: 45))

        let firstForumThread = app.buttons["确定性主帖：回复筛选与媒体布局"]
        let secondForumThread = app.buttons["单张超宽图片布局"]
        let otherForumThread = app.buttons["超长昵称、深色模式和辅助功能字号"]
        XCTAssertTrue(firstForumThread.exists)
        XCTAssertTrue(secondForumThread.exists)
        XCTAssertTrue(otherForumThread.exists)

        let forumMenu = app.buttons["thread-forum-menu-1001"]
        XCTAssertTrue(forumMenu.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForHittable(forumMenu, expected: true, timeout: 5))
        forumMenu.tap()

        let blockForum = app.buttons["屏蔽测试吧"]
        XCTAssertTrue(blockForum.waitForExistence(timeout: 5))
        blockForum.tap()

        XCTAssertTrue(
            firstForumThread.waitForNonExistence(timeout: 5),
            "屏蔽贴吧后，当前贴吧的第一条帖子应立即消失"
        )
        XCTAssertTrue(
            secondForumThread.waitForNonExistence(timeout: 5),
            "屏蔽贴吧后，同一贴吧的其他帖子也应一起消失"
        )
        XCTAssertTrue(
            otherForumThread.waitForExistence(timeout: 5),
            "屏蔽一个贴吧不能误删其他贴吧的帖子"
        )
    }

    func testThreadCanBeSavedAndOpenedFromSettings() {
        let app = launchApp(additionalArguments: ["UITEST_RESET_SAVED_THREADS"])
        openFirstThread(in: app)

        let more = app.buttons["更多"]
        XCTAssertTrue(more.waitForExistence(timeout: 8))
        more.tap()
        let save = app.buttons["保存到本地"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        let textOnly = app.buttons["仅正文"]
        XCTAssertTrue(textOnly.waitForExistence(timeout: 5))
        textOnly.tap()

        XCTAssertTrue(app.alerts["本地保存"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.alerts["本地保存"].staticTexts.element(boundBy: 1).label.contains("已保存主楼"))
        app.alerts["本地保存"].buttons["好"].tap()

        let back = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        let me = rootTab("我的", in: app)
        XCTAssertTrue(me.waitForExistence(timeout: 5))
        me.tap()

        let settingsEntry = app.descendants(matching: .any)["app-settings-entry"]
        XCTAssertTrue(revealBySwipingUp(settingsEntry, in: app, maxSwipes: 8))
        settingsEntry.tap()
        let savedEntry = app.buttons["settings-saved-threads-entry"]
        XCTAssertTrue(savedEntry.waitForExistence(timeout: 5))
        savedEntry.tap()

        XCTAssertTrue(app.navigationBars["本地保存的帖子"].waitForExistence(timeout: 5))
        let savedThread = app.descendants(matching: .any)["saved-thread-1001"]
        XCTAssertTrue(savedThread.waitForExistence(timeout: 5))
        savedThread.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["thread-main-title"].waitForExistence(timeout: 5)
        )
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "媒体需联网加载")).firstMatch.exists)
    }

    func testThreadMainPostBlocklistShowsExplicitBlockedStateInsteadOfReplies() {
        let app = launchApp(
            additionalArguments: ["UITEST_SEED_MAIN_POST_BLOCKLIST"]
        )

        openFirstThread(in: app)

        XCTAssertTrue(
            app.staticTexts["帖子已被本机屏蔽"].waitForExistence(timeout: 8)
        )
        XCTAssertFalse(app.buttons["thread-main-user-button"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["thread-reply-metadata"].exists)
    }

    func testThreadRecoversMainPostBeforeShowingReplies() {
        let app = launchApp(scenario: "missingMainThenRecovery")

        openFirstThread(in: app)

        XCTAssertTrue(app.buttons["thread-main-user-button"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["thread-reply-metadata"].exists)
        XCTAssertFalse(app.staticTexts["未能加载帖子主楼，请刷新后重试。"].exists)
    }

    func testThreadUsesExplicitHomeSummaryWhenFullMainPostRecoveryFails() {
        let app = launchApp(scenario: "missingMain")

        openFirstThread(in: app)

        XCTAssertTrue(
            app.descendants(matching: .any)["thread-main-summary-fallback-notice"]
                .waitForExistence(timeout: 8)
        )
        XCTAssertTrue(app.buttons["thread-main-user-button"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["thread-main-text"].exists)
        XCTAssertTrue(app.scrollViews["thread-detail-scroll-view"].waitForExistence(timeout: 5))
        // The fallback includes four images. One fling can end inside the
        // image stack, before the lazy list has created the first reply.
        let reply = app.descendants(matching: .any)["thread-reply-metadata"]
        XCTAssertTrue(revealBySwipingUp(reply, in: app, maxSwipes: 6))
        XCTAssertTrue(app.descendants(matching: .any)["thread-like-button-2002"].exists)
        XCTAssertFalse(app.staticTexts["未能加载帖子主楼，请刷新后重试。"].exists)
    }

    func testVoiceSummaryRequiresDetailAndPlaybackStatesRemainAccessible() {
        let app = launchApp(scenario: "voicePlayback")
        let successIdentifier = "voice-playback-\(String(repeating: "a", count: 32))"
        let failureIdentifier = "voice-playback-\(String(repeating: "b", count: 32))"

        let voiceThread = app.buttons["语音播放确定性夹具"]
        XCTAssertTrue(voiceThread.waitForExistence(timeout: 45))
        XCTAssertTrue(
            (voiceThread.value as? String)?.contains("[语音]") == true,
            "首页摘要应以可读文字表示语音"
        )
        XCTAssertFalse(
            app.descendants(matching: .any)[successIdentifier].exists,
            "首页摘要不应嵌入可播放控件"
        )

        openFirstThread(in: app)
        let success = app.descendants(matching: .any)[successIdentifier]
        XCTAssertTrue(success.waitForExistence(timeout: 8))
        assertMinimumTapTarget(success)
        XCTAssertEqual(success.label, "播放语音")
        XCTAssertTrue((success.value as? String)?.contains("时长") == true)

        success.tap()
        XCTAssertTrue(
            waitForAnyLabel(
                ["正在加载语音", "暂停语音", "重新播放语音"],
                on: success,
                timeout: 5
            )
        )
        XCTAssertTrue(waitForAnyLabel(["重新播放语音"], on: success, timeout: 12))
        success.tap()

        let failure = app.descendants(matching: .any)[failureIdentifier]
        let detailScrollView = app.scrollViews["thread-detail-scroll-view"]
        for _ in 0..<8 where failure.exists == false || failure.isHittable == false {
            detailScrollView.swipeUp()
        }
        XCTAssertTrue(failure.exists && failure.isHittable)
        failure.tap()
        XCTAssertTrue(waitForAnyLabel(["正在加载语音", "重新加载语音"], on: failure, timeout: 3))
        XCTAssertTrue(waitForAnyLabel(["重新加载语音"], on: failure, timeout: 5))
        for _ in 0..<8 where success.exists == false {
            detailScrollView.swipeDown()
        }
        XCTAssertEqual(
            success.label,
            "播放语音",
            "切换语音后旧控件必须回到非活动状态"
        )

        for _ in 0..<8 where failure.exists == false || failure.isHittable == false {
            detailScrollView.swipeUp()
        }
        XCTAssertTrue(failure.exists && failure.isHittable)
        failure.tap()
        XCTAssertTrue(waitForAnyLabel(["正在加载语音", "重新加载语音"], on: failure, timeout: 3))
        XCTAssertTrue(waitForAnyLabel(["重新加载语音"], on: failure, timeout: 5))
    }

    func testVoicePlaybackControlFitsAtAccessibilityXXXL() {
        let app = launchApp(
            scenario: "voicePlayback",
            additionalArguments: [
                "-UIPreferredContentSizeCategoryName",
                "UICTContentSizeCategoryAccessibilityXXXL"
            ]
        )
        openFirstThread(in: app)

        let identifier = "voice-playback-\(String(repeating: "a", count: 32))"
        let control = app.descendants(matching: .any)[identifier]
        XCTAssertTrue(control.waitForExistence(timeout: 8))
        XCTAssertTrue(control.isHittable)
        assertMinimumTapTarget(control)
        XCTAssertTrue(
            app.frame.insetBy(dx: 8, dy: 0).contains(control.frame),
            "无障碍大字体下语音控件不能超出屏幕"
        )
        XCTAssertEqual(control.label, "播放语音")
    }

    func testHomeForumMenuBlocksThreadWhoseForumNameIsMissing() {
        let app = launchApp(scenario: "forumIDOnly")
        let idOnlyThread = app.buttons["仅有吧ID的首页帖子"]
        let sameForumThread = app.buttons["同吧ID且有吧名的首页帖子"]
        let unrelatedThread = app.buttons["超长昵称、深色模式和辅助功能字号"]
        XCTAssertTrue(idOnlyThread.waitForExistence(timeout: 45))
        XCTAssertTrue(sameForumThread.exists)
        XCTAssertTrue(unrelatedThread.exists)

        let menu = app.buttons["thread-forum-menu-1801"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        XCTAssertEqual(menu.label, "该吧的更多帖子操作")
        menu.tap()

        let blockForum = app.buttons["屏蔽该吧"]
        XCTAssertTrue(blockForum.waitForExistence(timeout: 5))
        blockForum.tap()

        XCTAssertTrue(idOnlyThread.waitForNonExistence(timeout: 5))
        XCTAssertTrue(
            sameForumThread.waitForNonExistence(timeout: 5),
            "ID-only 屏蔽规则必须同时过滤同 FID 且随后补全吧名的帖子"
        )
        XCTAssertTrue(unrelatedThread.waitForExistence(timeout: 5))
    }

    func testThreadAuthorOpensPublicUserProfile() {
        let app = launchApp()
        openFirstThread(in: app)

        let userButton = app.buttons["thread-main-user-button"]
        XCTAssertTrue(userButton.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForHittable(userButton, expected: true, timeout: 5))
        userButton.tap()

        XCTAssertTrue(app.descendants(matching: .any)["user-profile-screen"].waitForExistence(timeout: 8))
        assertProfileName("合成内容作者", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["user-profile-metadata"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["user-profile-secondary-metadata"].exists)
        let avatar = app.descendants(matching: .any)["user-profile-avatar"]
        XCTAssertTrue(avatar.exists)
        XCTAssertEqual(avatar.frame.width, 56, accuracy: 1)
        XCTAssertEqual(avatar.frame.height, 56, accuracy: 1)
        let followButton = app.buttons["user-profile-follow-button"]
        XCTAssertTrue(followButton.exists)
        assertMinimumTapTarget(followButton)

        let agreeStat = app.descendants(matching: .any)["user-profile-agree-stat"]
        let followingStat = app.buttons["user-profile-following-stat"]
        let followersStat = app.buttons["user-profile-followers-stat"]
        XCTAssertTrue(agreeStat.exists)
        XCTAssertTrue(followingStat.exists)
        XCTAssertTrue(followersStat.exists)
        XCTAssertEqual(agreeStat.frame.midY, followingStat.frame.midY, accuracy: 1)
        XCTAssertEqual(followingStat.frame.midY, followersStat.frame.midY, accuracy: 1)
        XCTAssertTrue(app.buttons["user-profile-posts-tab"].exists)
        XCTAssertTrue(app.buttons["user-profile-thread-row-1001"].waitForExistence(timeout: 8))
        attachScreenshot(named: "fixture-public-user-profile-posts")

        let forumsTab = app.buttons["user-profile-forums-tab"]
        XCTAssertTrue(scrollToHittable(forumsTab, in: app.scrollViews["user-profile-screen"]))
        forumsTab.tap()
        XCTAssertTrue(app.buttons["user-profile-forum-row-0"].waitForExistence(timeout: 5))
        attachScreenshot(named: "fixture-public-user-profile")
    }

    func testPublicUserProfileHeaderFitsAtAccessibilityXXXL() {
        let app = launchApp(additionalArguments: [
            "-UIPreferredContentSizeCategoryName",
            "UICTContentSizeCategoryAccessibilityXXXL"
        ])
        openFirstThread(in: app)

        let userButton = app.buttons["thread-main-user-button"]
        XCTAssertTrue(userButton.waitForExistence(timeout: 8))
        userButton.tap()

        XCTAssertTrue(app.descendants(matching: .any)["user-profile-screen"].waitForExistence(timeout: 8))
        let avatar = app.descendants(matching: .any)["user-profile-avatar"]
        let primaryMetadata = app.descendants(matching: .any)["user-profile-metadata"]
        let secondaryMetadata = app.descendants(matching: .any)["user-profile-secondary-metadata"]
        let followButton = app.buttons["user-profile-follow-button"]
        let agreeStat = app.descendants(matching: .any)["user-profile-agree-stat"]
        let followingStat = app.buttons["user-profile-following-stat"]
        let followersStat = app.buttons["user-profile-followers-stat"]

        for element in [
            avatar,
            primaryMetadata,
            secondaryMetadata,
            followButton,
            agreeStat,
            followingStat,
            followersStat
        ] {
            XCTAssertTrue(element.waitForExistence(timeout: 8))
            let horizontalBounds = app.frame.insetBy(dx: 8, dy: 0)
            XCTAssertGreaterThanOrEqual(
                element.frame.minX,
                horizontalBounds.minX,
                "\(element.identifier) 左侧不能超出屏幕：\(element.frame)"
            )
            XCTAssertLessThanOrEqual(
                element.frame.maxX,
                horizontalBounds.maxX,
                "\(element.identifier) 右侧不能超出屏幕：\(element.frame)"
            )
        }

        for element in [followButton, agreeStat, followingStat, followersStat] {
            assertMinimumTapTarget(element)
        }
        XCTAssertFalse(
            avatar.frame.intersects(followButton.frame),
            "头像和关注按钮不能重叠：\(avatar.frame)，\(followButton.frame)"
        )
        XCTAssertFalse(
            agreeStat.frame.intersects(followingStat.frame),
            "获赞和关注统计不能重叠：\(agreeStat.frame)，\(followingStat.frame)"
        )
        XCTAssertFalse(
            followingStat.frame.intersects(followersStat.frame),
            "关注和粉丝统计不能重叠：\(followingStat.frame)，\(followersStat.frame)"
        )
        attachScreenshot(named: "fixture-public-user-profile-axxxl")
    }

    func testLongNamePublicUserProfileFitsInDarkMode() {
        let app = launchApp(
            additionalArguments: ["-dev.infinityf4p.tiebapure.appearance", "dark"],
            resetAppearance: false
        )
        let userButton = app.buttons["feed-user-button-2"]
        XCTAssertTrue(userButton.waitForExistence(timeout: 8))
        userButton.tap()

        XCTAssertTrue(app.descendants(matching: .any)["user-profile-screen"].waitForExistence(timeout: 8))
        let name = app.descendants(matching: .any)["user-profile-name"]
        let followButton = app.buttons["user-profile-follow-button"]
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        XCTAssertTrue(followButton.waitForExistence(timeout: 8))
        assertProfileName("这是一个特别长的合成用户名用于验证自动换行", in: app)
        XCTAssertLessThanOrEqual(name.frame.maxX, followButton.frame.minX + 1)
        assertMinimumTapTarget(followButton)
        XCTAssertLessThanOrEqual(followButton.frame.maxX, app.frame.maxX - 8)
        attachScreenshot(named: "fixture-public-user-profile-dark-long-name")
    }

    func testMissingProfileStillOpensPublicPostsAndRetriesWithoutShowingActions() {
        let app = launchApp(scenario: "missingProfileOnce")
        openFirstThread(in: app)
        app.buttons["thread-main-user-button"].tap()
        let partial = app.staticTexts["user-profile-public-posts-author"]
        XCTAssertTrue(partial.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["user-profile-thread-row-1001"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["user-profile-follow-button"].exists)
        XCTAssertFalse(app.buttons["user-profile-forums-tab"].exists)
        attachScreenshot(named: "fixture-profile-public-posts-only")
        app.buttons["重试"].firstMatch.tap()
        XCTAssertTrue(app.buttons["user-profile-follow-button"].waitForExistence(timeout: 8))
        XCTAssertFalse(partial.exists)
    }

    func testMissingProfileRespectsPrivatePosts() {
        let app = launchApp(scenario: "missingProfilePrivatePosts")
        openFirstThread(in: app)
        app.buttons["thread-main-user-button"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["user-profile-private-posts"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["user-profile-thread-row-1001"].exists)
        XCTAssertFalse(app.buttons["user-profile-follow-button"].exists)
    }

    func testPrivateUserProfileShowsExplicitPrivacyStates() {
        let app = launchApp(scenario: "privateProfile")
        openFirstThread(in: app)

        let userButton = app.buttons["thread-main-user-button"]
        XCTAssertTrue(userButton.waitForExistence(timeout: 8))
        userButton.tap()

        XCTAssertTrue(app.descendants(matching: .any)["user-profile-private-posts"].waitForExistence(timeout: 8))
        attachScreenshot(named: "fixture-private-user-profile-posts")
        let forumsTab = app.buttons["user-profile-forums-tab"]
        XCTAssertTrue(scrollToHittable(forumsTab, in: app.scrollViews["user-profile-screen"]))
        forumsTab.tap()
        XCTAssertTrue(app.descendants(matching: .any)["user-profile-private-forums"].waitForExistence(timeout: 5))
        attachScreenshot(named: "fixture-private-user-profile")
    }

    func testLoggedInAccountHeaderOpensOwnUserProfile() {
        let app = launchApp(account: "loggedIn")
        rootTab("我的", in: app).tap()

        let profileButton = app.buttons["me-user-profile-button"]
        XCTAssertTrue(profileButton.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForHittable(profileButton, expected: true, timeout: 5))
        profileButton.tap()

        XCTAssertTrue(app.descendants(matching: .any)["user-profile-screen"].waitForExistence(timeout: 8))
        assertProfileName("模拟登录用户", in: app)
        XCTAssertTrue(app.buttons["user-profile-edit-button"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["user-profile-follow-button"].exists)
    }

    func testExpiredSessionShowsPromptAndAutomaticallyLogsOut() {
        let app = launchApp(scenario: "expired", account: "loggedIn")

        let alert = app.alerts["登录已失效"]
        XCTAssertTrue(alert.waitForExistence(timeout: 8))
        XCTAssertTrue(
            alert.staticTexts["当前账号的登录状态已失效，应用将退出该账号，请重新登录。"].exists
        )
        alert.buttons["知道了"].tap()

        let meTab = rootTab("我的", in: app)
        XCTAssertTrue(meTab.waitForExistence(timeout: 5))
        meTab.tap()
        XCTAssertTrue(app.staticTexts["未登录也可以浏览公开帖子"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["登录百度账号"].exists)
        XCTAssertFalse(app.buttons["me-user-profile-button"].exists)
    }

    func testMessagesRetryOnlyTheFailedPageAfterAnEmptyPage() {
        verifyAccountPageRetry(entry: "me-messages-entry", row: "message-row-reply-1001-2002")
    }

    func testRelationshipsRetryOnlyTheFailedPageAfterAnEmptyPage() {
        verifyAccountPageRetry(entry: "followed-users-entry", row: "followed-user-row-1")
    }

    private func verifyAccountPageRetry(entry: String, row: String) {
        let app = launchApp(scenario: "accountPaginationFailure", account: "loggedIn")
        rootTab("我的", in: app).tap()
        let button = app.buttons[entry]
        XCTAssertTrue(waitForHittable(button, expected: true, timeout: 8))
        button.tap()
        let retry = app.buttons["重试"]
        XCTAssertTrue(waitForHittable(retry, expected: true, timeout: 8))
        retry.tap()
        XCTAssertTrue(app.buttons[row].waitForExistence(timeout: 5))
        XCTAssertFalse(retry.exists)
    }

    func testBlocklistSettingsAddCancelAndClearOnlyKeywords() {
        let app = launchApp()
        rootTab("我的", in: app).tap()
        for id in ["app-settings-entry", "settings-blocklist-entry"] {
            let entry = app.descendants(matching: .any)[id]
            XCTAssertTrue(revealBySwipingUp(entry, in: app, maxSwipes: 6))
            entry.tap()
        }
        for (kind, text) in [("keyword", "audit"), ("user", "alice")] {
            let field = app.textFields["blocklist-\(kind)-field"]
            XCTAssertTrue(waitForHittable(field, expected: true, timeout: 6))
            field.tap()
            field.typeText(text + "\n")
            XCTAssertTrue(app.buttons["blocklist-\(kind)-clear"].waitForExistence(timeout: 5))
        }
        let clear = app.buttons["blocklist-keyword-clear"]
        clear.tap()
        let dialog = app.sheets.firstMatch
        XCTAssertTrue(dialog.waitForExistence(timeout: 5))
        if dialog.buttons["取消"].exists {
            dialog.buttons["取消"].tap()
        } else {
            // Some systems present an anchored popover with no Cancel action.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.55)).tap()
        }
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5))
        XCTAssertTrue(waitForHittable(clear, expected: true, timeout: 5))
        clear.tap()
        let confirm = dialog.buttons["清空"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.staticTexts["blocklist-keyword-empty"].waitForExistence(timeout: 5))
        XCTAssertFalse(clear.exists)
        XCTAssertTrue(app.buttons["blocklist-user-clear"].exists)
    }

    func testMessagesGuestPromptAndLoggedInFixtureJourney() {
        var app = launchApp()
        rootTab("我的", in: app).tap()

        XCTAssertTrue(app.staticTexts["未登录也可以浏览公开帖子"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["登录百度账号"].exists)
        XCTAssertFalse(app.buttons["me-messages-entry"].exists)

        app.terminate()
        app = launchApp(account: "loggedIn")
        rootTab("我的", in: app).tap()

        let messagesEntry = app.buttons["me-messages-entry"]
        XCTAssertTrue(messagesEntry.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForHittable(messagesEntry, expected: true, timeout: 5))
        messagesEntry.tap()

        XCTAssertTrue(app.descendants(matching: .any)["messages-screen"].waitForExistence(timeout: 8))
        let replyRow = app.buttons["message-row-reply-1001-2002"]
        XCTAssertTrue(replyRow.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["这是回复我的第一条合成消息，内容完全离线生成。"].exists)

        let atSegment = app.segmentedControls.buttons["@我的"]
        XCTAssertTrue(atSegment.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForHittable(atSegment, expected: true, timeout: 5))
        atSegment.tap()

        let atRow = app.buttons["message-row-at-1001-2002"]
        XCTAssertTrue(atRow.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["@模拟登录用户 这是一条合成的提及消息。"].exists)
        XCTAssertTrue(waitForHittable(atRow, expected: true, timeout: 5))
        atRow.tap()

        XCTAssertTrue(app.buttons["更多"].waitForExistence(timeout: 8))
        XCTAssertTrue(waitForLabelContaining("已定位搜索命中回复", in: app, maxSwipes: 10))
    }

    func testIssue37MessagesThreadUserNavigationStaysResponsive() {
        let app = launchApp(account: "loggedIn")
        rootTab("我的", in: app).tap()

        let messagesEntry = app.buttons["me-messages-entry"]
        XCTAssertTrue(messagesEntry.waitForExistence(timeout: 8))
        messagesEntry.tap()
        let atSegment = app.segmentedControls.buttons["@我的"]
        XCTAssertTrue(atSegment.waitForExistence(timeout: 8))
        atSegment.tap()

        let atRow = app.buttons["message-row-at-1001-2002"]
        XCTAssertTrue(atRow.waitForExistence(timeout: 8))
        atRow.tap()
        XCTAssertTrue(app.buttons["更多"].waitForExistence(timeout: 8))

        let authorButton = visibleThreadAuthorButton(in: app)
        XCTAssertTrue(authorButton.exists)
        authorButton.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["user-profile-screen"]
                .waitForExistence(timeout: 8)
        )
    }

    func testIssue37BrowsingHistoryThreadUserNavigationStaysResponsive() {
        let app = launchApp()
        openFirstThread(in: app)
        app.navigationBars.buttons.firstMatch.tap()
        rootTab("我的", in: app).tap()

        XCTAssertTrue(waitForElement(named: "browsing-history-entry", in: app, maxSwipes: 4))
        app.buttons["browsing-history-entry"].tap()
        let historyRow = app.buttons["browsing-history-row-1001"]
        XCTAssertTrue(historyRow.waitForExistence(timeout: 8))
        historyRow.tap()
        XCTAssertTrue(app.buttons["更多"].waitForExistence(timeout: 8))

        let authorButton = visibleThreadAuthorButton(in: app)
        XCTAssertTrue(authorButton.exists)
        authorButton.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["user-profile-screen"]
                .waitForExistence(timeout: 8)
        )
    }

    func testIssue37ThreadFavoriteThreadUserNavigationStaysResponsive() {
        let app = launchApp(account: "loggedIn")
        openFirstThread(in: app)
        let favoriteButton = app.buttons["thread-favorite-button"]
        XCTAssertTrue(favoriteButton.waitForExistence(timeout: 8))
        favoriteButton.tap()
        expectation(
            for: NSPredicate(format: "label == %@", "取消收藏帖子"),
            evaluatedWith: favoriteButton
        )
        waitForExpectations(timeout: 5)
        app.navigationBars.buttons.firstMatch.tap()
        rootTab("我的", in: app).tap()

        XCTAssertTrue(waitForElement(named: "thread-favorites-entry", in: app, maxSwipes: 4))
        app.buttons["thread-favorites-entry"].tap()
        let favoriteRow = app.buttons["thread-favorite-row-1001"]
        XCTAssertTrue(favoriteRow.waitForExistence(timeout: 8))
        favoriteRow.tap()
        XCTAssertTrue(app.buttons["更多"].waitForExistence(timeout: 8))

        let authorButton = visibleThreadAuthorButton(in: app)
        XCTAssertTrue(authorButton.exists)
        authorButton.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["user-profile-screen"]
                .waitForExistence(timeout: 8)
        )
    }

    func testIssue37FollowedUserProfileThreadNavigationStaysResponsive() {
        let app = launchApp(account: "loggedIn")
        rootTab("我的", in: app).tap()
        let entry = app.buttons["followed-users-entry"]
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        entry.tap()

        let followedUser = app.buttons["followed-user-row-1"]
        XCTAssertTrue(followedUser.waitForExistence(timeout: 8))
        followedUser.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["user-profile-screen"]
                .waitForExistence(timeout: 8)
        )

        let thread = app.buttons["user-profile-thread-row-1002"]
        XCTAssertTrue(thread.waitForExistence(timeout: 8))
        XCTAssertTrue(scrollToHittable(thread, in: app.scrollViews["user-profile-screen"]))
        thread.tap()
        XCTAssertTrue(app.buttons["更多"].waitForExistence(timeout: 8))
    }

    func testIssue37FollowedForumThreadUserNavigationStaysResponsive() {
        let app = launchApp(account: "loggedIn")
        rootTab("我的", in: app).tap()
        let followedForums = app.buttons["关注的吧"]
        XCTAssertTrue(followedForums.waitForExistence(timeout: 8))
        followedForums.tap()

        let forumRow = app.buttons.matching(identifier: "followed-forum-row").firstMatch
        XCTAssertTrue(forumRow.waitForExistence(timeout: 8))
        forumRow.tap()
        XCTAssertTrue(app.navigationBars["测试吧"].waitForExistence(timeout: 8))
        openFirstThread(in: app)

        let authorButton = visibleThreadAuthorButton(in: app)
        XCTAssertTrue(authorButton.exists)
        authorButton.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["user-profile-screen"]
                .waitForExistence(timeout: 8)
        )
    }

    func testLoggedInUserCanToggleProfileFollowState() {
        let app = launchApp(account: "loggedIn")
        openFirstThread(in: app)

        let userButton = app.buttons["thread-main-user-button"]
        XCTAssertTrue(userButton.waitForExistence(timeout: 8))
        userButton.tap()

        let followButton = app.buttons["user-profile-follow-button"]
        XCTAssertTrue(followButton.waitForExistence(timeout: 8))
        XCTAssertEqual(followButton.label, "关注用户")
        followButton.tap()

        let unfollowButton = app.buttons["user-profile-follow-button"]
        let followed = NSPredicate(format: "label == %@", "取消关注")
        expectation(for: followed, evaluatedWith: unfollowButton)
        waitForExpectations(timeout: 5)
        unfollowButton.tap()

        let unfollowed = NSPredicate(format: "label == %@", "关注用户")
        expectation(for: unfollowed, evaluatedWith: followButton)
        waitForExpectations(timeout: 5)
    }

    func testLoggedInUserCanOpenFollowedUsersFromMe() {
        let app = launchApp(account: "loggedIn")
        rootTab("我的", in: app).tap()

        let entry = app.buttons["followed-users-entry"]
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForHittable(entry, expected: true, timeout: 5))
        entry.tap()

        XCTAssertTrue(
            app.descendants(matching: .any)["followed-users-screen"]
                .waitForExistence(timeout: 8)
        )
        let followedUser = app.buttons["followed-user-row-1"]
        XCTAssertTrue(followedUser.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForHittable(followedUser, expected: true, timeout: 5))
        XCTAssertTrue(app.staticTexts["另一个合成关注用户"].exists)

        followedUser.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["user-profile-screen"]
                .waitForExistence(timeout: 8)
        )
        XCTAssertTrue(app.staticTexts["合成内容作者"].waitForExistence(timeout: 8))

        let unfollowButton = app.buttons["user-profile-follow-button"]
        expectation(for: NSPredicate(format: "label == %@", "取消关注"), evaluatedWith: unfollowButton)
        waitForExpectations(timeout: 5)
        unfollowButton.tap()
        expectation(for: NSPredicate(format: "label == %@", "关注用户"), evaluatedWith: unfollowButton)
        waitForExpectations(timeout: 5)

        middleSwipeRight(in: app)
        XCTAssertTrue(
            app.descendants(matching: .any)["followed-users-screen"]
                .waitForExistence(timeout: 5),
            "关注用户主页右划只能返回关注用户列表"
        )
        XCTAssertTrue(
            followedUser.waitForNonExistence(timeout: 5),
            "在目标主页取消关注后，返回时应移除来源行但不能越级退出列表"
        )
        XCTAssertTrue(app.buttons["followed-user-row-2"].exists)
        middleSwipeRight(in: app)
        XCTAssertTrue(app.navigationBars["我的"].waitForExistence(timeout: 5))
    }

    func testOwnProfileFollowingCountTracksNestedUnfollow() {
        let app = launchApp(account: "loggedIn")
        rootTab("我的", in: app).tap()

        let profileButton = app.buttons["me-user-profile-button"]
        XCTAssertTrue(profileButton.waitForExistence(timeout: 8))
        profileButton.tap()

        let followingStat = app.buttons["user-profile-following-stat"]
        XCTAssertTrue(followingStat.waitForExistence(timeout: 8))
        XCTAssertEqual(followingStat.label, "关注74")
        followingStat.tap()

        let followedUser = app.buttons["followed-user-row-1"]
        XCTAssertTrue(followedUser.waitForExistence(timeout: 8))
        followedUser.tap()

        let unfollowButton = app.buttons["user-profile-follow-button"]
        expectation(for: NSPredicate(format: "label == %@", "取消关注"), evaluatedWith: unfollowButton)
        waitForExpectations(timeout: 5)
        unfollowButton.tap()
        expectation(for: NSPredicate(format: "label == %@", "关注用户"), evaluatedWith: unfollowButton)
        waitForExpectations(timeout: 5)

        middleSwipeRight(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["followed-users-screen"].waitForExistence(timeout: 5))
        XCTAssertTrue(followedUser.waitForNonExistence(timeout: 5))

        middleSwipeRight(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["user-profile-screen"].waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "label == %@", "关注73"), evaluatedWith: followingStat)
        waitForExpectations(timeout: 5)
    }

    func testLoggedInUserCanUnfollowForumAndOpenFollowerList() {
        let app = launchApp(account: "loggedIn")
        rootTab("进吧", in: app).tap()

        let forumRow = app.buttons.matching(identifier: "forum-hub-forum-row").firstMatch
        XCTAssertTrue(forumRow.waitForExistence(timeout: 8))
        forumRow.tap()

        let followButton = app.buttons["forum-follow-button"]
        XCTAssertTrue(followButton.waitForExistence(timeout: 8))
        expectation(
            for: NSPredicate(format: "label == %@", "取消关注本吧"),
            evaluatedWith: followButton
        )
        waitForExpectations(timeout: 5)
        XCTAssertTrue(waitForHittable(followButton, expected: true, timeout: 5))
        followButton.tap()
        expectation(
            for: NSPredicate(format: "label == %@", "关注本吧"),
            evaluatedWith: followButton
        )
        waitForExpectations(timeout: 5)

        middleSwipeRight(in: app)
        rootTab("我的", in: app).tap()
        let forumListEntry = app.buttons["关注的吧"]
        XCTAssertTrue(forumListEntry.waitForExistence(timeout: 8))
        forumListEntry.tap()
        XCTAssertTrue(app.navigationBars["关注的吧"].waitForExistence(timeout: 8))
        XCTAssertFalse(
            app.buttons.matching(NSPredicate(format: "label == %@", "进入测试吧")).firstMatch.exists,
            "取消关注后，关注吧列表不能继续显示旧条目"
        )

        middleSwipeRight(in: app)
        rootTab("首页", in: app).tap()
        openFirstThread(in: app)
        let userButton = app.buttons["thread-main-user-button"]
        XCTAssertTrue(userButton.waitForExistence(timeout: 8))
        userButton.tap()

        let followersStat = app.buttons["user-profile-followers-stat"]
        XCTAssertTrue(followersStat.waitForExistence(timeout: 8))
        followersStat.tap()
        XCTAssertTrue(app.descendants(matching: .any)["followers-screen"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["follower-user-row-4"].waitForExistence(timeout: 8))

        middleSwipeRight(in: app)
        XCTAssertTrue(
            app.descendants(matching: .any)["user-profile-screen"].waitForExistence(timeout: 5),
            "粉丝列表右划只能返回当前用户主页"
        )
    }

    func testMeFollowRowsMatchBrowsingRowHeight() {
        let app = launchApp(account: "loggedIn")
        rootTab("我的", in: app).tap()

        let followedUsers = app.buttons["followed-users-entry"]
        let followedForums = app.buttons["关注的吧"]
        let favorites = app.buttons["thread-favorites-entry"]
        let history = app.buttons["browsing-history-entry"]
        XCTAssertTrue(followedUsers.waitForExistence(timeout: 8))
        XCTAssertTrue(followedForums.exists)
        XCTAssertTrue(favorites.exists)
        XCTAssertTrue(history.exists)

        let baselineHeight = favorites.frame.height
        XCTAssertGreaterThanOrEqual(baselineHeight, 44)
        XCTAssertEqual(history.frame.height, baselineHeight, accuracy: 1)
        XCTAssertEqual(followedUsers.frame.height, baselineHeight, accuracy: 1)
        XCTAssertEqual(followedForums.frame.height, baselineHeight, accuracy: 1)
    }

    func testLoggedInUserCanLikeThreadReplyAndSubpost() {
        let app = launchApp(scenario: "subpostReference", account: "loggedIn")
        openFirstThread(in: app)

        let mainLikeButton = app.buttons["thread-main-like-button"]
        XCTAssertTrue(mainLikeButton.waitForExistence(timeout: 8))
        XCTAssertEqual(mainLikeButton.label, "点赞")
        XCTAssertTrue(mainLikeButton.value as? String == "当前12个赞")
        mainLikeButton.tap()
        XCTAssertTrue(waitForLikeState(mainLikeButton, label: "取消点赞", count: 13))

        XCTAssertTrue(waitForElement(named: "thread-like-button-2002", in: app, maxSwipes: 12))
        let replyLikeButton = app.buttons["thread-like-button-2002"]
        XCTAssertEqual(replyLikeButton.label, "点赞")
        replyLikeButton.tap()
        XCTAssertTrue(waitForLikeState(replyLikeButton, label: "取消点赞", count: 4))

        XCTAssertTrue(waitForElement(named: "查看全部4条回复", in: app, maxSwipes: 8))
        app.buttons["查看全部4条回复"].tap()
        XCTAssertTrue(app.navigationBars["2楼的回复(4条)"].waitForExistence(timeout: 8))

        let parentLikeButton = app.buttons["thread-subpost-parent-like-button"]
        XCTAssertTrue(parentLikeButton.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForLikeState(parentLikeButton, label: "取消点赞", count: 4))

        XCTAssertTrue(waitForElement(named: "thread-subpost-like-button-3051", in: app, maxSwipes: 8))
        let subpostLikeButton = app.buttons["thread-subpost-like-button-3051"]
        XCTAssertEqual(subpostLikeButton.label, "点赞")
        subpostLikeButton.tap()
        XCTAssertTrue(waitForLikeState(subpostLikeButton, label: "取消点赞", count: 1))
    }

    func testHomeCommentAndLikeActionsAreInteractive() {
        let app = launchApp(
            account: "loggedIn",
            additionalArguments: ["UITEST_RESET_CONTENT_SUBMISSION"]
        )

        let comments = app.buttons["home-comments-button-1001"]
        XCTAssertTrue(comments.waitForExistence(timeout: 20))
        XCTAssertTrue(comments.isHittable)
        assertMinimumTapTarget(comments)
        comments.tap()

        let replyControls = app.buttons["thread-reply-controls"]
        XCTAssertTrue(replyControls.waitForExistence(timeout: 10))
        let detailScrollView = app.scrollViews["thread-detail-scroll-view"]
        XCTAssertTrue(
            waitForHittable(replyControls, expected: true, timeout: 5),
            "回复控件未进入可点击区域：controls=\(replyControls.frame), app=\(app.frame), scroll=\(detailScrollView.frame)"
        )

        let backButton = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        backButton.tap()

        let like = app.buttons["home-like-button-1001"]
        XCTAssertTrue(like.waitForExistence(timeout: 8))
        XCTAssertTrue(like.isHittable)
        assertMinimumTapTarget(like)
        XCTAssertEqual(like.label, "点赞")
        XCTAssertEqual(like.value as? String, "当前12个赞")
        like.tap()
        XCTAssertTrue(waitForLikeState(like, label: "取消点赞", count: 13))
    }

    func testHomeLikeFinishesWhileThreadCoversTheFeed() {
        let app = launchApp(
            scenario: "slow",
            account: "loggedIn",
            additionalArguments: ["UITEST_RESET_CONTENT_SUBMISSION"]
        )

        let like = app.buttons["home-like-button-1001"]
        XCTAssertTrue(like.waitForExistence(timeout: 20))
        XCTAssertEqual(like.value as? String, "当前12个赞")
        like.tap()

        openFirstThread(in: app)
        let backButton = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        backButton.tap()

        let updatedLike = app.buttons["home-like-button-1001"]
        XCTAssertTrue(updatedLike.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForLikeState(updatedLike, label: "取消点赞", count: 13))
    }

    func testLoggedInUserCanAcknowledgeComposeRiskSaveDraftAndPublishThread() {
        let app = launchApp(
            account: "loggedIn",
            additionalArguments: ["UITEST_RESET_CONTENT_SUBMISSION"]
        )
        openFirstFollowedForum(in: app)

        let newThreadButton = app.buttons["forum-new-thread-button"]
        XCTAssertTrue(newThreadButton.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForHittable(newThreadButton, expected: true, timeout: 5))

        newThreadButton.tap()
        let riskAlert = app.alerts["实验性发布功能"]
        XCTAssertTrue(riskAlert.waitForExistence(timeout: 8))
        XCTAssertTrue(riskAlert.staticTexts.element(matching: NSPredicate(
            format: "label CONTAINS %@",
            "应用不会自动重发"
        )).exists)
        riskAlert.buttons["取消"].tap()
        XCTAssertTrue(riskAlert.waitForNonExistence(timeout: 5))
        XCTAssertTrue(
            app.navigationBars["测试吧"].waitForExistence(timeout: 5),
            "取消风险提示后应回到吧页，且不能触发发布"
        )

        newThreadButton.tap()
        XCTAssertTrue(riskAlert.waitForExistence(timeout: 8))
        riskAlert.buttons["了解并继续"].tap()

        let title = "UI自动化草稿主题"
        let body = "这是一段确定性的夹具正文"
        let titleField = app.textFields["帖子标题"]
        let bodyEditor = app.textViews["正文内容"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 8))
        titleField.tap()
        titleField.typeText(title)
        let bodyWasInitiallyVisible = bodyEditor.waitForExistence(timeout: 8)
        if bodyWasInitiallyVisible == false {
            let composerScrollView = app.scrollViews.firstMatch
            if composerScrollView.exists {
                composerScrollView.swipeUp()
            }
        }
        XCTAssertTrue(
            bodyWasInitiallyVisible || bodyEditor.waitForExistence(timeout: 5),
            "新帖编辑器滚动后仍应显示正文输入区"
        )
        bodyEditor.tap()
        bodyEditor.typeText(body)
        XCTAssertEqual(titleField.value as? String, title)
        XCTAssertEqual(bodyEditor.value as? String, body)

        let emoticonButton = app.buttons["表情"]
        XCTAssertTrue(waitForHittable(emoticonButton, expected: true, timeout: 10))
        emoticonButton.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))
        let insertEmoticon = app.buttons["content-composer-emoticon-image_emoticon1"]
        XCTAssertTrue(insertEmoticon.waitForExistence(timeout: 15))
        XCTAssertTrue(waitForHittable(insertEmoticon, expected: true, timeout: 10))
        insertEmoticon.tap()
        XCTAssertTrue(waitForValueContaining("#(呵呵)", on: bodyEditor, timeout: 5))

        let saveDraftButton = app.buttons["保存草稿"]
        XCTAssertTrue(waitForHittable(saveDraftButton, expected: true, timeout: 5))
        saveDraftButton.tap()
        XCTAssertTrue(app.staticTexts["草稿已保存"].waitForExistence(timeout: 8))

        let cancelComposer = app.navigationBars["发布新帖"].buttons["取消"]
        XCTAssertTrue(cancelComposer.waitForExistence(timeout: 5))
        cancelComposer.tap()
        XCTAssertTrue(app.navigationBars["测试吧"].waitForExistence(timeout: 5))

        newThreadButton.tap()
        XCTAssertFalse(
            riskAlert.waitForExistence(timeout: 1),
            "同一安装确认风险后不应重复提示"
        )
        XCTAssertTrue(titleField.waitForExistence(timeout: 8))
        XCTAssertTrue(bodyEditor.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForValueContaining(title, on: titleField, timeout: 5))
        XCTAssertTrue(waitForValueContaining(body, on: bodyEditor, timeout: 5))
        XCTAssertTrue(waitForValueContaining("#(呵呵)", on: bodyEditor, timeout: 5))

        let sendButton = app.navigationBars["发布新帖"].buttons["发送"]
        XCTAssertTrue(waitForHittable(sendButton, expected: true, timeout: 5))
        sendButton.tap()
        XCTAssertTrue(
            app.navigationBars["发布新帖"].waitForNonExistence(timeout: 10),
            "夹具发送成功后应关闭编辑器"
        )
        XCTAssertTrue(
            app.navigationBars[title].waitForExistence(timeout: 10),
            "发布成功后应进入刚发布的新主题"
        )
        XCTAssertTrue(
            app.descendants(matching: .any).matching(
                NSPredicate(
                    format: "identifier == %@ AND (label CONTAINS %@ OR value CONTAINS %@)",
                    "thread-main-text",
                    body,
                    body
                )
            ).firstMatch.waitForExistence(timeout: 10),
            "刚发布主题的正文和作者必须来自本次提交，不能使用固定夹具内容"
        )
    }

    func testLoggedInUserCanReplyToFloorAndReturnsToUpdatedSubpostList() {
        let app = launchApp(
            scenario: "subpostReference",
            account: "loggedIn",
            additionalArguments: ["UITEST_RESET_CONTENT_SUBMISSION"]
        )
        openFirstThread(in: app)

        XCTAssertTrue(
            waitForElement(named: "thread-reply-button-2002", in: app, maxSwipes: 12)
        )
        app.buttons["thread-reply-button-2002"].tap()

        let riskAlert = app.alerts["实验性发布功能"]
        XCTAssertTrue(riskAlert.waitForExistence(timeout: 8))
        riskAlert.buttons["了解并继续"].tap()

        let body = "UI自动化楼层回复"
        let bodyEditor = app.textViews["正文内容"]
        XCTAssertTrue(bodyEditor.waitForExistence(timeout: 8))
        bodyEditor.tap()
        bodyEditor.typeText(body)

        let sendButton = app.buttons["发送"]
        XCTAssertTrue(waitForHittable(sendButton, expected: true, timeout: 5))
        sendButton.tap()

        XCTAssertTrue(
            bodyEditor.waitForNonExistence(timeout: 10),
            "发送成功后应关闭楼层回复编辑器"
        )
        XCTAssertTrue(
            app.navigationBars.matching(
                NSPredicate(format: "identifier BEGINSWITH %@", "2楼的回复")
            ).firstMatch.waitForExistence(timeout: 10),
            "发送成功后应回到当前帖子并打开对应楼中楼"
        )
        XCTAssertTrue(
            app.descendants(matching: .any).matching(
                NSPredicate(
                    format: "identifier == %@ AND (label CONTAINS %@ OR value CONTAINS %@)",
                    "thread-subpost-text",
                    body,
                    body
                )
            ).firstMatch.waitForExistence(timeout: 10),
            "新回复应在更新后的楼中楼中可见"
        )
    }

    func testReplySettingDefaultsOffEnablesRepliesAndPersistsAcrossRelaunch() {
        var app = launchApp(
            account: "loggedIn",
            additionalArguments: ["UITEST_RESET_CONTENT_SUBMISSION_RISK"]
        )
        rootTab("我的", in: app).tap()

        let settingsEntry = app.descendants(matching: .any)["app-settings-entry"]
        XCTAssertTrue(revealBySwipingUp(settingsEntry, in: app, maxSwipes: 8))
        settingsEntry.tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 8))

        let repliesToggle = app.switches["settings-replies-enabled-toggle"]
        XCTAssertTrue(repliesToggle.waitForExistence(timeout: 5))
        XCTAssertEqual(repliesToggle.value as? String, "0", "回帖设置必须默认关闭")
        repliesToggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(waitForSwitch(repliesToggle, value: "1"))

        app.terminate()
        app = launchApp(
            account: "loggedIn",
            additionalArguments: ["UITEST_PRESERVE_CONTENT_SUBMISSION_SETTINGS"]
        )
        rootTab("我的", in: app).tap()
        let persistedSettingsEntry = app.descendants(matching: .any)["app-settings-entry"]
        XCTAssertTrue(revealBySwipingUp(persistedSettingsEntry, in: app, maxSwipes: 8))
        persistedSettingsEntry.tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 8))

        let persistedToggle = app.switches["settings-replies-enabled-toggle"]
        XCTAssertTrue(persistedToggle.waitForExistence(timeout: 5))
        XCTAssertEqual(persistedToggle.value as? String, "1", "重启后应保留已开启的回帖设置")
    }

    func testDisabledPostingAndLikesHideWriteActionsButKeepEveryLikeCount() {
        var app = launchApp(scenario: "subpostReference", account: "loggedIn")
        rootTab("我的", in: app).tap()

        let settingsEntry = app.descendants(matching: .any)["app-settings-entry"]
        XCTAssertTrue(revealBySwipingUp(settingsEntry, in: app, maxSwipes: 8))
        settingsEntry.tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 8))

        let newThreadsToggle = app.switches["settings-new-threads-enabled-toggle"]
        let likesToggle = app.switches["settings-likes-enabled-toggle"]
        XCTAssertTrue(newThreadsToggle.waitForExistence(timeout: 5))
        XCTAssertTrue(likesToggle.waitForExistence(timeout: 5))
        XCTAssertEqual(newThreadsToggle.value as? String, "1")
        XCTAssertEqual(likesToggle.value as? String, "1")
        newThreadsToggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        likesToggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(waitForSwitch(newThreadsToggle, value: "0"))
        XCTAssertTrue(waitForSwitch(likesToggle, value: "0"))

        app.terminate()
        app = launchApp(
            scenario: "subpostReference",
            account: "loggedIn",
            additionalArguments: ["UITEST_PRESERVE_CONTENT_SUBMISSION_SETTINGS"]
        )
        openFirstFollowedForum(in: app)
        XCTAssertFalse(
            app.buttons["forum-new-thread-button"].waitForExistence(timeout: 2),
            "关闭发帖后不应保留发布入口"
        )
        openFirstThread(in: app)

        assertLikeCountIsReadOnly(identifier: "thread-main-like-button", in: app)
        XCTAssertTrue(
            revealBySwipingUp(
                app.descendants(matching: .any)["thread-like-button-2002"],
                in: app,
                maxSwipes: 12
            )
        )
        assertLikeCountIsReadOnly(identifier: "thread-like-button-2002", in: app)

        XCTAssertTrue(waitForElement(named: "查看全部4条回复", in: app, maxSwipes: 8))
        app.buttons["查看全部4条回复"].tap()
        XCTAssertTrue(app.navigationBars["2楼的回复(4条)"].waitForExistence(timeout: 8))
        assertLikeCountIsReadOnly(identifier: "thread-subpost-parent-like-button", in: app)
        XCTAssertTrue(
            revealBySwipingUp(
                app.descendants(matching: .any)["thread-subpost-like-button-3051"],
                in: app,
                maxSwipes: 8
            )
        )
        assertLikeCountIsReadOnly(identifier: "thread-subpost-like-button-3051", in: app)
    }

    func testReaderCanEnableRepliesOnlyAfterConfirmation() {
        let app = launchApp(scenario: "success", account: "loggedIn")
        openFirstThread(in: app)
        let enable = app.buttons["thread-enable-replies"]
        XCTAssertTrue(revealBySwipingUp(enable, in: app, maxSwipes: 8))
        let composer = app.buttons["thread-compose-reply-button"]
        XCTAssertFalse(composer.exists)
        enable.tap()
        let alert = app.alerts["开启回帖？"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["取消"].tap()
        XCTAssertFalse(composer.exists)
        enable.tap()
        alert.buttons["开启回帖"].tap()
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        XCTAssertFalse(app.textViews["正文内容"].exists)
    }

    func testGuestCanFindReplySettingFromThreadMenuAndStillNeedsLogin() {
        let app = launchApp()
        openFirstThread(in: app)
        let entry = app.buttons["thread-compose-reply-button"]
        XCTAssertFalse(entry.exists)
        app.swipeUp()
        let more = app.buttons["更多"]
        // iOS 18 can mark the menu wrapper as non-hittable. Exercise the
        // actual toolbar action and require its menu to become interactive.
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        XCTAssertTrue(app.buttons["复制链接"].waitForExistence(timeout: 5))
        let enable = app.buttons["thread-menu-enable-replies"]
        XCTAssertTrue(enable.waitForExistence(timeout: 5))
        attachScreenshot(named: "fixture-reply-menu")
        enable.tap()
        let consent = app.alerts["开启回帖？"]
        XCTAssertTrue(consent.waitForExistence(timeout: 5))
        consent.buttons["开启回帖"].tap()
        XCTAssertTrue(waitForHittable(entry, expected: true, timeout: 5))
        entry.tap()
        let message = app.alerts["提示"].staticTexts["登录后才能回复帖子。"]
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertFalse(app.textViews["正文内容"].exists)
    }

    func testEnabledReplySettingShowsHittableThreadEntry() {
        let app = launchApp(
            account: "loggedIn",
            additionalArguments: ["UITEST_RESET_CONTENT_SUBMISSION"]
        )
        openFirstThread(in: app)

        let replyEntry = app.buttons["thread-compose-reply-button"]
        XCTAssertTrue(replyEntry.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForHittable(replyEntry, expected: true, timeout: 5))
        replyEntry.tap()

        let riskAlert = app.alerts["实验性发布功能"]
        XCTAssertTrue(riskAlert.waitForExistence(timeout: 8))
        riskAlert.buttons["了解并继续"].tap()
        XCTAssertTrue(app.navigationBars["回复帖子"].waitForExistence(timeout: 8))
    }

    func testPlainTextTapOpensCorrectMainFloorAndSubpostComposer() {
        let app = launchApp(
            scenario: "subpostReference",
            account: "loggedIn",
            additionalArguments: ["UITEST_RESET_CONTENT_SUBMISSION"]
        )
        openFirstThread(in: app)

        let mainText = app.descendants(matching: .any)["thread-main-text"]
        XCTAssertTrue(mainText.waitForExistence(timeout: 8))
        mainText.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.18)).tap()

        let riskAlert = app.alerts["实验性发布功能"]
        XCTAssertTrue(riskAlert.waitForExistence(timeout: 8))
        riskAlert.buttons["了解并继续"].tap()
        assertReplyComposer(
            navigationTitle: "回复用户",
            prompt: "回复 合成内容作者",
            in: app
        )
        app.navigationBars["回复用户"].buttons["取消"].tap()

        let floorText = app.descendants(matching: .any).matching(identifier: "thread-reply-text")
            .matching(NSPredicate(
                format: "label CONTAINS %@ OR value CONTAINS %@",
                "确定性回复内容",
                "确定性回复内容"
            ))
            .firstMatch
        XCTAssertTrue(revealBySwipingUp(floorText, in: app, maxSwipes: 12))
        floorText.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.35)).tap()
        assertReplyComposer(
            navigationTitle: "回复用户",
            prompt: "回复 很长很长的合成回复用户名用于布局测试",
            in: app
        )
        app.navigationBars["回复用户"].buttons["取消"].tap()

        XCTAssertTrue(waitForElement(named: "查看全部4条回复", in: app, maxSwipes: 12))
        app.buttons["查看全部4条回复"].tap()
        XCTAssertTrue(app.navigationBars["2楼的回复(4条)"].waitForExistence(timeout: 8))

        let subpostText = app.descendants(matching: .any)
            .matching(identifier: "thread-subpost-text")
            .matching(NSPredicate(
                format: "label CONTAINS %@ OR value CONTAINS %@",
                "楼中楼参考布局回复2",
                "楼中楼参考布局回复2"
            ))
            .firstMatch
        XCTAssertTrue(revealBySwipingUp(subpostText, in: app, maxSwipes: 8))
        subpostText.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5)).tap()
        assertReplyComposer(
            navigationTitle: "回复用户",
            prompt: "回复 合成内容作者",
            in: app
        )
        app.navigationBars["回复用户"].buttons["取消"].tap()
        XCTAssertTrue(app.navigationBars["2楼的回复(4条)"].waitForExistence(timeout: 5))
    }

    func testLiveAccountContentLifecycle() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["TIEBAPURE_RUN_LIVE_ACCOUNT_UI"] == "1" else {
            throw XCTSkip("真实账号冒烟仅在显式启用时运行。")
        }

        let mode = environment["TIEBAPURE_LIVE_ACCOUNT_MODE"] ?? "read"
        guard ["read", "write", "resume", "resumeSubpost", "cleanup"].contains(mode) else {
            return XCTFail("未知的真实账号测试模式。")
        }
        let forumName = environment["TIEBAPURE_LIVE_FORUM"]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard mode != "write" || !forumName.isEmpty else {
            return XCTFail("发布测试必须显式指定测试吧。")
        }
        let token = environment["TIEBAPURE_LIVE_TEST_TOKEN"]
            ?? String(UUID().uuidString.prefix(8))
        let title = environment["TIEBAPURE_LIVE_THREAD_TITLE"]
            ?? "TiebaPure 测试 \(token)"
        let threadBody = environment["TIEBAPURE_LIVE_THREAD_BODY"]
            ?? "TiebaPure 真实账号低频测试，请忽略。标记：\(token)"

        let app = XCUIApplication()
        app.launch()

        let meTab = rootTab("我的", in: app)
        XCTAssertTrue(meTab.waitForExistence(timeout: 20))
        meTab.tap()
        XCTAssertTrue(app.buttons["me-user-profile-button"].waitForExistence(timeout: 10))

        if mode == "cleanup" {
            openLiveTestThreadFromHistory(title: title, in: app)
            deleteCurrentLiveTestThread(in: app)
            return
        }

        if mode == "write" || mode == "resume" || mode == "resumeSubpost" {
            let settingsEntry = app.descendants(matching: .any)["app-settings-entry"]
            XCTAssertTrue(settingsEntry.waitForExistence(timeout: 10))
            settingsEntry.tap()

            let repliesToggle = app.switches["settings-replies-enabled-toggle"]
            XCTAssertTrue(repliesToggle.waitForExistence(timeout: 10))
            if (repliesToggle.value as? String) != "1" {
                repliesToggle.coordinate(
                    withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)
                ).tap()
            }
            let repliesEnabled = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value == %@", "1"),
                object: repliesToggle
            )
            XCTAssertEqual(XCTWaiter.wait(for: [repliesEnabled], timeout: 5), .completed)

            let settingsBackButton = app.navigationBars["设置"].buttons.firstMatch
            XCTAssertTrue(settingsBackButton.waitForExistence(timeout: 5))
            settingsBackButton.tap()
        }

        let bodyEditor = app.textViews["正文内容"]
        let submissionError = app.descendants(matching: .any)[
            "content-composer-submission-error"
        ]
        var forumNavigationBar: XCUIElement?

        if mode == "resume" || mode == "resumeSubpost" {
            openLiveTestThreadFromHistory(title: title, in: app)
        } else {
            let followedForums = app.buttons["关注的吧"]
            XCTAssertTrue(followedForums.waitForExistence(timeout: 10))
            followedForums.tap()

            if mode == "read" {
                let row = forumName.isEmpty
                    ? app.buttons.matching(identifier: "followed-forum-row").firstMatch
                    : app.buttons.matching(NSPredicate(format: "label CONTAINS %@", forumName)).firstMatch
                guard row.waitForExistence(timeout: 20) else {
                    return XCTFail("未找到可查看的关注吧。")
                }
                row.tap()
                // Posting is off by default. Do not enable it just to test navigation.
                XCTAssertTrue(app.buttons["forum-more-menu"].waitForExistence(timeout: 15))
                XCTAssertTrue(app.buttons["forum-follow-button"].exists)
                return
            }

            let targetForum = app.buttons.matching(
                NSPredicate(format: "label CONTAINS %@", forumName)
            ).firstMatch
            XCTAssertTrue(targetForum.waitForExistence(timeout: 20), "未找到指定的测试吧。")
            targetForum.tap()

            let resolvedForumNavigationBar = app.navigationBars.matching(
                NSPredicate(format: "identifier CONTAINS %@", forumName)
            ).firstMatch
            XCTAssertTrue(resolvedForumNavigationBar.waitForExistence(timeout: 15))
            forumNavigationBar = resolvedForumNavigationBar
            let newThreadButton = app.buttons["forum-new-thread-button"]
            XCTAssertTrue(newThreadButton.waitForExistence(timeout: 10))

            guard mode == "write" else { return }

            newThreadButton.tap()
            let riskAlert = app.alerts["实验性发布功能"]
            if riskAlert.waitForExistence(timeout: 2) {
                riskAlert.buttons["了解并继续"].tap()
            }

            let titleField = app.textFields["帖子标题"]
            XCTAssertTrue(titleField.waitForExistence(timeout: 10))
            XCTAssertTrue(bodyEditor.waitForExistence(timeout: 10))
            titleField.tap()
            titleField.typeText(title)
            bodyEditor.tap()
            bodyEditor.typeText(threadBody)

            let sendThread = app.navigationBars["发布新帖"].buttons["发送"]
            XCTAssertTrue(waitForHittable(sendThread, expected: true, timeout: 5))
            sendThread.tap()
            let threadComposer = app.navigationBars["发布新帖"]
            let submissionDeadline = Date().addingTimeInterval(30)
            while threadComposer.exists, submissionError.exists == false, Date() < submissionDeadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
            XCTAssertFalse(
                submissionError.exists,
                "真实发帖被服务端明确拒绝：\(submissionError.label)"
            )
            XCTAssertFalse(threadComposer.exists, "真实发帖请求未完成")
            XCTAssertTrue(app.descendants(matching: .any)["thread-main-text"].waitForExistence(timeout: 30))
        }

        if mode != "resumeSubpost" {
            let threadReply = environment["TIEBAPURE_LIVE_THREAD_REPLY"]
                ?? "普通回帖测试 \(token)"
            let threadReplyButton = app.buttons["thread-compose-reply-button"]
            XCTAssertTrue(threadReplyButton.waitForExistence(timeout: 10))
            threadReplyButton.tap()
            XCTAssertTrue(bodyEditor.waitForExistence(timeout: 10))
            bodyEditor.tap()
            bodyEditor.typeText(threadReply)
            let sendReply = app.navigationBars["回复帖子"].buttons["发送"]
            XCTAssertTrue(waitForHittable(sendReply, expected: true, timeout: 5))
            sendReply.tap()
            waitForLiveSubmissionToFinish(
                editor: bodyEditor,
                error: submissionError,
                timeout: 30
            )
            XCTAssertFalse(
                submissionError.exists,
                "真实普通回帖被服务端明确拒绝：\(submissionError.label)"
            )
            XCTAssertFalse(bodyEditor.exists, "普通回帖请求未完成")
        }

        let floorReplyButton = app.buttons.matching(
            NSPredicate(format: "label == %@", "回复第2楼")
        ).firstMatch
        let threadScrollView = app.scrollViews["thread-detail-scroll-view"]
        for _ in 0..<12 where floorReplyButton.exists == false || floorReplyButton.isHittable == false {
            threadScrollView.swipeUp()
        }
        XCTAssertTrue(floorReplyButton.exists && floorReplyButton.isHittable)
        floorReplyButton.tap()
        XCTAssertTrue(bodyEditor.waitForExistence(timeout: 10))
        bodyEditor.tap()
        let floorReply = environment["TIEBAPURE_LIVE_FLOOR_REPLY"]
            ?? "楼层回复测试 \(token)"
        bodyEditor.typeText(floorReply)
        let sendFloorReply = app.buttons["发送"]
        XCTAssertTrue(waitForHittable(sendFloorReply, expected: true, timeout: 5))
        sendFloorReply.tap()
        waitForLiveSubmissionToFinish(
            editor: bodyEditor,
            error: submissionError,
            timeout: 30
        )
        XCTAssertFalse(
            submissionError.exists,
            "真实楼层回复被服务端明确拒绝：\(submissionError.label)"
        )
        XCTAssertFalse(bodyEditor.exists, "楼层回复请求未完成")

        let subpostNavigationBar = app.navigationBars.matching(
            NSPredicate(format: "identifier CONTAINS %@", "楼的回复")
        ).firstMatch
        XCTAssertTrue(subpostNavigationBar.waitForExistence(timeout: 30))
        let subpostReplyButton = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "subpost-reply-button-")
        ).firstMatch
        XCTAssertTrue(subpostReplyButton.waitForExistence(timeout: 20))
        subpostReplyButton.tap()
        XCTAssertTrue(bodyEditor.waitForExistence(timeout: 10))
        bodyEditor.tap()
        let subpostReply = environment["TIEBAPURE_LIVE_SUBPOST_REPLY"]
            ?? "楼中楼回复测试 \(token)"
        bodyEditor.typeText(subpostReply)
        let sendSubpostReply = app.buttons["发送"]
        XCTAssertTrue(waitForHittable(sendSubpostReply, expected: true, timeout: 5))
        sendSubpostReply.tap()
        waitForLiveSubmissionToFinish(
            editor: bodyEditor,
            error: submissionError,
            timeout: 30
        )
        XCTAssertFalse(
            submissionError.exists,
            "真实楼中楼回复被服务端明确拒绝：\(submissionError.label)"
        )
        XCTAssertFalse(bodyEditor.exists, "楼中楼回复请求未完成")

        let closeSubposts = subpostNavigationBar.buttons["完成"]
        XCTAssertTrue(closeSubposts.waitForExistence(timeout: 10))
        closeSubposts.tap()
        XCTAssertTrue(app.descendants(matching: .any)["thread-main-text"].waitForExistence(timeout: 10))

        deleteCurrentLiveTestThread(in: app, forumNavigationBar: forumNavigationBar)
    }

    private func waitForLiveSubmissionToFinish(
        editor: XCUIElement,
        error: XCUIElement,
        timeout: TimeInterval
    ) {
        let deadline = Date().addingTimeInterval(timeout)
        while editor.exists, error.exists == false, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
    }

    private func openLiveTestThreadFromHistory(title: String, in app: XCUIApplication) {
        let historyEntry = app.buttons["browsing-history-entry"]
        XCTAssertTrue(
            waitForElement(named: "browsing-history-entry", in: app, maxSwipes: 4),
            "未找到浏览历史入口"
        )
        historyEntry.tap()
        XCTAssertTrue(app.navigationBars["浏览历史"].waitForExistence(timeout: 10))

        let targetThread = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", title)
        ).firstMatch
        XCTAssertTrue(
            targetThread.waitForExistence(timeout: 10),
            "浏览历史中没有待处理的测试帖：\(title)"
        )
        targetThread.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["thread-main-text"]
                .waitForExistence(timeout: 20)
        )
    }

    private func deleteCurrentLiveTestThread(
        in app: XCUIApplication,
        forumNavigationBar: XCUIElement? = nil
    ) {
        let more = app.buttons["更多"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        more.tap()
        let delete = app.buttons["thread-delete-own-thread"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        let confirmDelete = app.buttons["删除帖子"]
        XCTAssertTrue(confirmDelete.waitForExistence(timeout: 5))
        confirmDelete.tap()
        if let forumNavigationBar {
            XCTAssertTrue(
                forumNavigationBar.waitForExistence(timeout: 30),
                "删除测试帖后应返回测试吧"
            )
        } else {
            XCTAssertTrue(
                app.navigationBars["浏览历史"].waitForExistence(timeout: 30),
                "从浏览历史删除测试帖后应返回浏览历史"
            )
        }
    }

    func testComposerBlocksEditingWhenDraftReadFailsUntilRetrySucceeds() {
        let app = launchApp(
            account: "loggedIn",
            additionalArguments: [
                "UITEST_RESET_CONTENT_SUBMISSION",
                "UITEST_FAIL_CONTENT_DRAFT_LOAD_ONCE"
            ]
        )
        openFirstFollowedForum(in: app)

        let newThreadButton = app.buttons["forum-new-thread-button"]
        XCTAssertTrue(newThreadButton.waitForExistence(timeout: 8))
        newThreadButton.tap()

        let draftLoadError = app.descendants(matching: .any)[
            "content-composer-draft-load-error"
        ]
        XCTAssertTrue(draftLoadError.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["无法恢复草稿"].exists)
        XCTAssertTrue(app.staticTexts["本机草稿读取失败。可以重试，或临时编辑并保留原草稿。"].exists)
        XCTAssertFalse(
            app.textFields["帖子标题"].exists,
            "读取草稿失败时不能展示可能覆盖旧草稿的编辑器"
        )
        XCTAssertFalse(app.alerts["实验性发布功能"].exists)

        let retryButton = app.buttons["重试"]
        XCTAssertTrue(retryButton.waitForExistence(timeout: 5))
        retryButton.tap()

        let riskAlert = app.alerts["实验性发布功能"]
        XCTAssertTrue(riskAlert.waitForExistence(timeout: 8))
        riskAlert.buttons["了解并继续"].tap()
        XCTAssertTrue(app.textFields["帖子标题"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.textViews["正文内容"].waitForExistence(timeout: 8))

        app.navigationBars["发布新帖"].buttons["取消"].tap()
        XCTAssertTrue(app.navigationBars["测试吧"].waitForExistence(timeout: 5))
    }

    func testTemporaryComposerKeepsRiskPromptAndCannotOverwriteOriginalDraft() {
        let app = launchApp(
            account: "loggedIn",
            additionalArguments: ["UITEST_RESET_CONTENT_SUBMISSION", "UITEST_FAIL_CONTENT_DRAFT_LOAD_ONCE"]
        )
        openFirstFollowedForum(in: app)
        app.buttons["forum-new-thread-button"].tap()
        let open = app.buttons["content-composer-temporary-edit"]
        XCTAssertTrue(open.waitForExistence(timeout: 8))
        open.tap()
        let risk = app.alerts["实验性发布功能"]
        XCTAssertTrue(risk.waitForExistence(timeout: 8))
        risk.buttons["了解并继续"].tap()
        let field = app.textFields["帖子标题"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["保存草稿"].exists)
        field.tap()
        field.typeText("临时内容")
        app.navigationBars["发布新帖"].buttons["取消"].tap()
        let discard = app.buttons["放弃更改"].firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["保存草稿并关闭"].exists)
        discard.tap()
        XCTAssertTrue(app.navigationBars["测试吧"].waitForExistence(timeout: 5))
    }

    @discardableResult
    private func beginNewThreadInFollowedForum(_ app: XCUIApplication) -> XCUIElement {
        openFirstFollowedForum(in: app)

        let newThreadButton = app.buttons["forum-new-thread-button"]
        XCTAssertTrue(newThreadButton.waitForExistence(timeout: 8))
        newThreadButton.tap()
        let riskAlert = app.alerts["实验性发布功能"]
        XCTAssertTrue(riskAlert.waitForExistence(timeout: 8))
        riskAlert.buttons["了解并继续"].tap()
        XCTAssertTrue(riskAlert.waitForNonExistence(timeout: 8))
        return newThreadButton
    }

    func testComposerPaddingTransfersFocusBetweenTitleAndBody() throws {
        let app = launchApp(
            account: "loggedIn",
            additionalArguments: ["UITEST_RESET_CONTENT_SUBMISSION"]
        )
        beginNewThreadInFollowedForum(app)
        let title = app.textFields["帖子标题"]
        let body = app.textViews["正文内容"]
        let appFrame = app.frame
        func tap(x: CGFloat, y: CGFloat) {
            app.coordinate(withNormalizedOffset: .zero).withOffset(
                CGVector(dx: x - appFrame.minX, dy: y - appFrame.minY)
            ).tap()
        }
        func tapTitleEdge(_ direction: CGFloat) throws {
            let frame = try XCTUnwrap(waitForStableFrame(of: title, consecutiveSamples: 3))
            // The painted title is at least 44 points tall. Tap within that
            // area, outside the single line of text at the default font size.
            tap(x: frame.midX, y: frame.midY + direction * 18)
        }
        try tapTitleEdge(-1)
        title.typeText("标题")
        XCTAssertEqual(title.value as? String, "标题")
        let frame = try XCTUnwrap(waitForStableFrame(of: body, consecutiveSamples: 3))
        // Keep this tap in the first visible line on short portrait screens.
        tap(x: frame.minX - 4, y: min(frame.midY, frame.minY + 22))
        body.typeText("正文")
        XCTAssertEqual(body.value as? String, "正文")
        try tapTitleEdge(1)
        title.typeText("新")
        XCTAssertEqual(body.value as? String, "正文")
        let updated = try XCTUnwrap(title.value as? String)
        XCTAssertEqual(updated.count, 3)
        XCTAssertEqual(updated.replacingOccurrences(of: "新", with: ""), "标题")
        attachScreenshot(named: "fixture-composer-padded-edges")
    }

    private func assertCleared(_ field: XCUIElement, afterDeleting text: String) throws {
        // A single accessibility snapshot keeps the value and placeholder
        // in sync. Allow the final key event to reach SwiftUI without ever
        // sending more deletes or changing the selection.
        let deadline = Date().addingTimeInterval(3)
        while true {
            let snapshot = try field.snapshot()
            let remaining = snapshot.value as? String ?? ""
            if remaining.isEmpty || remaining == snapshot.placeholderValue { return }
            if Date() >= deadline {
                return XCTFail("删除「\(text)」后，\(snapshot.identifier) 仍显示「\(remaining)」")
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
    }

    func testComposerKeepsChineseTextAcrossRapidTypingAndClearing() throws {
        let app = launchApp(
            account: "loggedIn",
            additionalArguments: ["UITEST_RESET_CONTENT_SUBMISSION"]
        )
        beginNewThreadInFollowedForum(app)
        let title = app.textFields["帖子标题"]
        let body = app.textViews["正文内容"]
        for (field, finalText) in [(title, "标题仍可编辑"), (body, "正文仍可编辑")] {
            XCTAssertNotNil(waitForStableFrame(of: field, consecutiveSamples: 3))
            XCTAssertTrue(waitForHittable(field, expected: true, timeout: 8))
            field.tap()
            // An empty editor and a shortening selection both exercise the
            // update order. Send each burst without waiting between keys.
            for text in ["下滑退出前应询问是否保存", "第二次输入也要逐字保留"] {
                field.typeText(text)
                XCTAssertEqual(field.value as? String, text)
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: text.count))
                try assertCleared(field, afterDeleting: text)
            }
            field.typeText(finalText)
            XCTAssertEqual(field.value as? String, finalText)
        }
        XCTAssertEqual(title.value as? String, "标题仍可编辑")
    }

    func testComposerPromptsForUnsavedChangesFromCancelAndSwipeDismissal() {
        let app = launchApp(
            account: "loggedIn",
            additionalArguments: ["UITEST_RESET_CONTENT_SUBMISSION"]
        )
        let newThreadButton = beginNewThreadInFollowedForum(app)
        let riskAlert = app.alerts["实验性发布功能"]

        let savedTitle = "未保存退出确认主题"
        let savedBody = "下滑退出前应询问是否保存"
        let titleField = app.textFields["帖子标题"]
        let bodyEditor = app.textViews["正文内容"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 8))
        titleField.tap()
        titleField.typeText(savedTitle)
        bodyEditor.tap()
        bodyEditor.typeText(savedBody)
        XCTAssertEqual(titleField.value as? String, savedTitle)
        XCTAssertEqual(bodyEditor.value as? String, savedBody)

        let cancelButton = app.navigationBars["发布新帖"].buttons["取消"]
        cancelButton.tap()
        XCTAssertTrue(app.buttons["继续编辑"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["保存草稿并关闭"].exists)
        XCTAssertTrue(app.buttons["放弃更改"].exists)
        app.buttons["继续编辑"].tap()
        XCTAssertTrue(app.navigationBars["发布新帖"].waitForExistence(timeout: 5))

        let dragStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08))
        let dragEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
        dragStart.press(forDuration: 0.1, thenDragTo: dragEnd)
        XCTAssertTrue(
            app.buttons["保存草稿并关闭"].waitForExistence(timeout: 5),
            "有未保存内容时，下滑关闭也必须弹出保存选择"
        )
        app.buttons["保存草稿并关闭"].tap()
        XCTAssertTrue(app.navigationBars["测试吧"].waitForExistence(timeout: 8))

        newThreadButton.tap()
        XCTAssertFalse(riskAlert.waitForExistence(timeout: 1))
        XCTAssertTrue(titleField.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForValueContaining(savedTitle, on: titleField, timeout: 5))
        XCTAssertTrue(waitForValueContaining(savedBody, on: bodyEditor, timeout: 5))

        titleField.tap()
        titleField.typeText("临时修改")
        cancelButton.tap()
        XCTAssertTrue(app.buttons["放弃更改"].waitForExistence(timeout: 5))
        app.buttons["放弃更改"].tap()
        XCTAssertTrue(app.navigationBars["测试吧"].waitForExistence(timeout: 8))

        newThreadButton.tap()
        XCTAssertTrue(titleField.waitForExistence(timeout: 8))
        XCTAssertEqual(
            titleField.value as? String,
            savedTitle,
            "放弃本次修改后，之前明确保存的草稿必须保持不变"
        )
        cancelButton.tap()
        XCTAssertTrue(app.navigationBars["测试吧"].waitForExistence(timeout: 5))
    }

    func testLargeLikeCountsStayOnOneLineAtTheTrailingEdge() {
        let app = launchApp(scenario: "largeLikeCount", account: "loggedIn")
        openFirstThread(in: app)

        let mainLike = app.buttons["thread-main-like-button"]
        XCTAssertTrue(mainLike.waitForExistence(timeout: 8))
        assertTrailingLikeControl(
            mainLike,
            fullCount: 9_876,
            authorID: 1,
            isMainPost: true,
            in: app
        )

        XCTAssertTrue(waitForElement(named: "thread-like-button-2002", in: app, maxSwipes: 12))
        let replyLike = app.buttons["thread-like-button-2002"]
        assertTrailingLikeControl(
            replyLike,
            fullCount: 123_456,
            authorID: 2,
            isMainPost: false,
            in: app
        )

        XCTAssertTrue(waitForElement(named: "查看全部4条回复", in: app, maxSwipes: 8))
        app.buttons["查看全部4条回复"].tap()
        XCTAssertTrue(app.navigationBars["2楼的回复(4条)"].waitForExistence(timeout: 8))

        let subpostLike = app.buttons["thread-subpost-like-button-3061"]
        XCTAssertTrue(subpostLike.waitForExistence(timeout: 8))
        assertTrailingLikeControl(
            subpostLike,
            fullCount: 98_765,
            authorID: 4,
            isMainPost: false,
            in: app
        )
        attachScreenshot(named: "fixture-trailing-single-line-large-like-counts")
    }

    func testPullingHomeFeedRefreshesContentAndReplacesExistingRows() {
        let app = launchApp(scenario: "refreshUpdate")

        let firstRow = threadRows(in: app).firstMatch
        XCTAssertTrue(firstRow.waitForExistence(timeout: 45))
        let originalThread = app.buttons["确定性主帖：回复筛选与媒体布局"]
        XCTAssertTrue(originalThread.waitForExistence(timeout: 5))
        XCTAssertFalse(app.searchFields.firstMatch.exists)
        XCTAssertTrue(
            waitForHittable(app.buttons["home-search-button"], expected: true, timeout: 5)
        )

        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.20))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.34))
        start.press(forDuration: 0.1, thenDragTo: end)

        XCTAssertTrue(app.buttons["下拉刷新已更新"].waitForExistence(timeout: 5))
        XCTAssertTrue(originalThread.waitForNonExistence(timeout: 3), "刷新后不应拼接之前加载的帖子")
        let refreshedRow = threadRows(in: app).firstMatch
        // The segmented control now sits between the bar and the first feed row.
        let navigationBar = app.navigationBars["首页"]
        let segment = app.segmentedControls.buttons["热点"]
        XCTAssertTrue(segment.exists)
        XCTAssertGreaterThanOrEqual(segment.frame.minY, navigationBar.frame.maxY - 1)
        XCTAssertLessThanOrEqual(segment.frame.minY - navigationBar.frame.maxY, 24)
        let rowGap = refreshedRow.frame.minY - segment.frame.maxY
        XCTAssertGreaterThanOrEqual(rowGap, -1)
        XCTAssertLessThanOrEqual(rowGap, 24)
    }

    func testShortPullRefreshesThreadDetailAtSameDistanceAsHome() {
        let app = launchApp(scenario: "refreshUpdate")
        openFirstThread(in: app)

        let mainText = app.descendants(matching: .any)["thread-main-text"]
        XCTAssertTrue(mainText.waitForExistence(timeout: 8))
        XCTAssertFalse(
            mainText.label.contains("帖子下拉刷新已更新") ||
                (mainText.value as? String)?.contains("帖子下拉刷新已更新") == true
        )

        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.20))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.34))
        start.press(forDuration: 0.1, thenDragTo: end)

        let refreshed = NSPredicate(
            format: "label CONTAINS %@ OR value CONTAINS %@",
            "帖子下拉刷新已更新",
            "帖子下拉刷新已更新"
        )
        expectation(for: refreshed, evaluatedWith: mainText)
        waitForExpectations(timeout: 8)
    }

    func testHomeAndThreadRefreshKeepTopIndicatorsVisible() {
        let app = launchApp(
            scenario: "refreshUpdate",
            additionalArguments: ["UITEST_EXTENDED_REFRESH_ANIMATION"]
        )
        XCTAssertTrue(threadRows(in: app).firstMatch.waitForExistence(timeout: 45))
        let homeScrollView = app.scrollViews["home-feed-scroll-view"]
        XCTAssertTrue(homeScrollView.waitForExistence(timeout: 5))

        let homeStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.20))
        let homeEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.34))
        homeStart.press(forDuration: 0.1, thenDragTo: homeEnd)
        let homeRefresh = app.descendants(matching: .any)["home-refresh-animation"]
        XCTAssertTrue(
            homeRefresh.waitForExistence(timeout: 2)
        )
        assertRefreshRevealMatchesGroupedBackground(
            in: app,
            scrollContainer: homeScrollView,
            refreshIndicator: homeRefresh,
            context: "首页刷新保持态"
        )
        attachScreenshot(named: "fixture-home-refresh-indicator")

        openFirstThread(in: app)
        let threadScrollView = app.scrollViews["thread-detail-scroll-view"]
        XCTAssertTrue(threadScrollView.waitForExistence(timeout: 5))
        let threadStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.20))
        let threadEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.34))
        threadStart.press(forDuration: 0.1, thenDragTo: threadEnd)
        let threadRefresh = app.descendants(matching: .any)["thread-refresh-animation"]
        XCTAssertTrue(
            threadRefresh.waitForExistence(timeout: 2)
        )
        assertRefreshRevealMatchesGroupedBackground(
            in: app,
            scrollContainer: threadScrollView,
            refreshIndicator: threadRefresh,
            context: "帖子页刷新保持态"
        )
        attachScreenshot(named: "fixture-thread-refresh-indicator")
    }

    func testPullingDownAwayFromHomeTopDoesNotRefresh() {
        let app = launchApp(
            scenario: "refreshUpdate",
            additionalArguments: ["UITEST_EXTENDED_REFRESH_ANIMATION"]
        )

        let homeScrollView = app.scrollViews["home-feed-scroll-view"]
        let firstThread = app.buttons["确定性主帖：回复筛选与媒体布局"]
        XCTAssertTrue(homeScrollView.waitForExistence(timeout: 10))
        XCTAssertTrue(firstThread.waitForExistence(timeout: 45))
        for _ in 0..<6 where firstThread.isHittable {
            homeScrollView.swipeUp()
        }
        XCTAssertFalse(firstThread.isHittable, "测试必须先让首页明确离开顶部")

        let refreshAnimation = app.descendants(matching: .any)["home-refresh-animation"]
        XCTAssertFalse(refreshAnimation.exists)

        let start = homeScrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.48))
        let end = homeScrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.66))
        start.press(forDuration: 0.1, thenDragTo: end)

        XCTAssertFalse(
            refreshAnimation.waitForExistence(timeout: 1.5),
            "首页不在顶部时向下滑动不得触发刷新"
        )
    }

    func testDiagonalRightSwipeAtHomeTopDoesNotTriggerRefresh() {
        let app = launchApp(
            scenario: "refreshUpdate",
            additionalArguments: ["UITEST_EXTENDED_REFRESH_ANIMATION"]
        )
        let originalThread = app.buttons["确定性主帖：回复筛选与媒体布局"]
        XCTAssertTrue(originalThread.waitForExistence(timeout: 45))

        let refreshAnimation = app.descendants(matching: .any)["home-refresh-animation"]
        let diagonalStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.20))
        let diagonalEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.32))
        diagonalStart.press(forDuration: 0.1, thenDragTo: diagonalEnd)

        XCTAssertFalse(
            refreshAnimation.waitForExistence(timeout: 1.5),
            "以横向为主的右划即使带有下移分量，也不得触发刷新"
        )
        let topic = app.buttons["hot-topic-row-7"]
        XCTAssertTrue(topic.waitForExistence(timeout: 5), "横向分量占主导的手势应切换到热点")
        XCTAssertFalse(app.descendants(matching: .any)["hot-thread-refresh-animation"].exists)
        app.segmentedControls.buttons["推荐"].tap()
        XCTAssertTrue(originalThread.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["下拉刷新已更新"].exists)

        let verticalStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.20))
        let verticalEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.34))
        verticalStart.press(forDuration: 0.1, thenDragTo: verticalEnd)
        XCTAssertTrue(
            app.buttons["下拉刷新已更新"].waitForExistence(timeout: 8),
            "切回推荐后，下一次正常纵向下拉仍应可刷新"
        )
    }

    func testPullingEmptyForumStateLoadsContent() {
        let app = launchApp(
            scenario: "emptyThenSuccess",
            additionalArguments: ["UITEST_EXTENDED_REFRESH_ANIMATION"]
        )

        rootTab("进吧", in: app).tap()
        let forumField = app.textFields["输入吧名"]
        XCTAssertTrue(forumField.waitForExistence(timeout: 10))
        forumField.tap()
        forumField.typeText("测试")
        let enterForum = app.buttons["进入贴吧"]
        XCTAssertTrue(waitForHittable(enterForum, expected: true, timeout: 5))
        enterForum.tap()

        XCTAssertTrue(app.navigationBars["测试吧"].waitForExistence(timeout: 10))
        let emptyTitle = app.staticTexts["暂无帖子"]
        XCTAssertTrue(emptyTitle.waitForExistence(timeout: 10))
        let stateScrollView = app.scrollViews["forum-threads-scroll-view"]
        XCTAssertTrue(stateScrollView.exists)

        let shortPullDelta = min(96 / max(stateScrollView.frame.height, 1), 0.22)
        let start = stateScrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.20))
        let end = stateScrollView.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.20 + shortPullDelta)
        )
        start.press(forDuration: 0.2, thenDragTo: end)

        let firstRefreshAnimation = app.descendants(matching: .any)["forum-refresh-animation"]
        XCTAssertTrue(
            firstRefreshAnimation.waitForExistence(timeout: 2),
            "空态松手后应保留统一的顶部刷新符号"
        )
        XCTAssertTrue(threadRows(in: app).firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(
            firstRefreshAnimation.exists,
            "空态切换为帖子列表时不得提前销毁刷新符号和顶部占位"
        )
        XCTAssertTrue(
            firstRefreshAnimation.waitForNonExistence(timeout: 8)
        )

        let navigationBar = app.navigationBars["测试吧"]
        XCTAssertTrue(navigationBar.exists)
        let categoryPicker = app.otherElements["forum-category-picker"]
        XCTAssertTrue(categoryPicker.waitForExistence(timeout: 5))
        let forumScrollView = app.scrollViews["forum-threads-scroll-view"]
        XCTAssertTrue(forumScrollView.waitForExistence(timeout: 5))
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        for cycle in 1...4 {
            // On iOS 26 the ScrollView accessibility frame includes the
            // navigation-bar region even though its visible content starts
            // below it. Begin inside the first post rather than that region.
            let pullStart = forumScrollView.coordinate(
                withNormalizedOffset: CGVector(dx: 0.5, dy: 0.20)
            )
            let pullEnd = forumScrollView.coordinate(
                withNormalizedOffset: CGVector(dx: 0.5, dy: 0.20 + shortPullDelta)
            )
            pullStart.press(forDuration: 0.1, thenDragTo: pullEnd)

            let refreshAnimation = app.descendants(matching: .any)["forum-refresh-animation"]
            XCTAssertTrue(
                refreshAnimation.waitForExistence(timeout: 2),
                "第\(cycle)次刷新没有显示统一的顶部动画"
            )
            let refreshedTitle = app.buttons["贴吧连续刷新第\(cycle)轮"]
            XCTAssertTrue(
                refreshedTitle.waitForExistence(timeout: 8),
                "第\(cycle)次连续刷新没有完成"
            )
            XCTAssertTrue(
                refreshAnimation.waitForNonExistence(timeout: 8),
                "第\(cycle)次刷新动画没有在任务完成后收起"
            )
            let firstRow = threadRows(in: app).firstMatch
            guard let stableFrame = waitForStableFrame(of: firstRow) else {
                return XCTFail("第\(cycle)次刷新后首行布局没有稳定")
            }
            XCTAssertGreaterThanOrEqual(
                stableFrame.minY - categoryPicker.frame.maxY,
                -1,
                "第\(cycle)次刷新后首行不得与分类栏重叠"
            )
            XCTAssertLessThanOrEqual(
                stableFrame.minY - categoryPicker.frame.maxY,
                24,
                "第\(cycle)次刷新后顶部不得残留额外空白"
            )
        }
    }

    func testClearingDiagnosticsInvalidatesPreparedExport() {
        let app = launchApp(additionalArguments: [
            "-dev.infinityf4p.tiebapure.diagnostics.logging-enabled", "YES"
        ])
        XCTAssertTrue(threadRows(in: app).firstMatch.waitForExistence(timeout: 20))
        rootTab("我的", in: app).tap()
        let settings = app.descendants(matching: .any)["app-settings-entry"]
        XCTAssertTrue(revealBySwipingUp(settings, in: app, maxSwipes: 8))
        settings.tap()
        let log = app.descendants(matching: .any)["settings-diagnostics-entry"].firstMatch
        XCTAssertTrue(revealBySwipingUp(log, in: app, maxSwipes: 8))
        log.tap()
        let prepare = app.buttons["diagnostics-export-button"]
        XCTAssertTrue(prepare.waitForExistence(timeout: 5))
        XCTAssertTrue(prepare.isEnabled)
        prepare.tap()
        let share = app.descendants(matching: .any)["diagnostics-export-share"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 5))
        app.buttons["diagnostics-clear-button"].tap()
        XCTAssertTrue(share.waitForNonExistence(timeout: 5))
        XCTAssertTrue(prepare.waitForExistence(timeout: 5))
        XCTAssertFalse(prepare.isEnabled)
        XCTAssertTrue(app.descendants(matching: .any)["diagnostics-empty"].firstMatch.exists)
    }

    func testHotCategoryFailureRetryAndRetirementKeepRowsInSync() {
        let app = launchApp(scenario: "hotCategories", disableAnimations: false)
        let hot = app.segmentedControls.buttons["热点"]
        guard hot.waitForExistence(timeout: 10) else { return XCTFail("缺少首页分页") }
        hot.tap()
        let allThread = app.buttons["确定性主帖：回复筛选与媒体布局"]
        let techThread = app.buttons["单张超宽图片布局"]
        let tech = app.buttons["hot-thread-tab-tech"]
        guard allThread.waitForExistence(timeout: 8) else { return XCTFail("未显示热点") }
        assertMinimumTapTarget(tech)
        attachScreenshot(named: "fixture-hot-categories")
        tech.tap()
        let retry = app.buttons["重试"].firstMatch
        guard retry.waitForExistence(timeout: 5) else { return XCTFail("未显示分类错误") }
        XCTAssertTrue(tech.isSelected)
        XCTAssertFalse(allThread.exists)
        XCTAssertFalse(techThread.exists)
        retry.tap()
        XCTAssertTrue(techThread.waitForExistence(timeout: 8))
        XCTAssertFalse(allThread.exists)
        app.buttons["hot-thread-tab-gone"].tap()
        XCTAssertTrue(allThread.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["hot-thread-tab-all"].isSelected)
        XCTAssertFalse(techThread.exists)
        XCTAssertFalse(app.buttons["超长昵称、深色模式和辅助功能字号"].exists)
    }

    func testHomeTabReselectRetriesTheVisibleHotCategory() {
        assertFailedHotCategoryRecovers { app in
            rootTab("首页", in: app).tap()
        }
    }

    func testHotToolbarRefreshCanRecoverAFailedCategory() {
        assertFailedHotCategoryRecovers { app in
            app.buttons["home-refresh-button"].tap()
        }
    }

    func testForegroundKeepsTheHotCategoryUntilManualRefresh() throws {
        #if targetEnvironment(simulator)
        if usesDuoDriver { try requireDuoDriver() }
        #endif
        assertFailedHotCategoryRecovers { app in
            returnFromBackground(app)
            XCTAssertTrue(app.buttons["hot-thread-tab-tech"].isSelected)
            XCTAssertFalse(app.buttons["单张超宽图片布局"].waitForExistence(timeout: 2))
            XCTAssertTrue(app.buttons["重试"].firstMatch.isHittable)
            rootTab("首页", in: app).tap()
        }
    }

    private var usesDuoDriver: Bool {
        let environment = ProcessInfo.processInfo.environment
        return environment["TIEBAPURE_DUO"] == "1" || environment["SIMULATOR_DEVICE_NAME"] == "TiebaPure Duo CI"
    }

    private func returnFromBackground(_ app: XCUIApplication) {
        func waitUntilInactive() -> XCUIApplication.State {
            // The device event returns before the system app switch animation.
            // We can also miss the brief interval before suspension.
            let deadline = Date().addingTimeInterval(15)
            var state = app.state
            while state == .runningForeground && Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
                state = app.state
            }
            return state
        }

        if usesDuoDriver {
            // The Duo simulator ignores the simulated Home key.
            let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
            settings.activate()
            XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 20))
        } else {
            XCUIDevice.shared.press(.home)
        }
        var state = waitUntilInactive()
        #if targetEnvironment(simulator)
        if !usesDuoDriver && state == .runningForeground {
            // Retry only the simulator's undelivered hardware key. Launching
            // a different app mid-transition can race SpringBoard on iOS 27.
            print("Still in foreground after 15 seconds, sending the simulator Home key again")
            XCUIDevice.shared.press(.home)
            state = waitUntilInactive()
        }
        #endif
        guard state == .runningBackground || state == .runningBackgroundSuspended else {
            return XCTFail("未成功进入后台，应用状态 \(state.rawValue)")
        }
        print("Background state", state.rawValue, "before activation")
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
    }

    private func assertFailedHotCategoryRecovers(refresh: (XCUIApplication) -> Void) {
        let app = launchApp(scenario: "hotCategories", disableAnimations: false)
        let hot = app.segmentedControls.buttons["热点"]
        guard hot.waitForExistence(timeout: 10) else { return XCTFail("缺少首页分页") }
        hot.tap()
        let tech = app.buttons["hot-thread-tab-tech"]
        guard tech.waitForExistence(timeout: 8) else { return XCTFail("未显示分类") }
        tech.tap()
        let retry = app.buttons["重试"].firstMatch
        guard retry.waitForExistence(timeout: 5) else { return XCTFail("未显示分类错误") }
        refresh(app)
        XCTAssertTrue(app.buttons["单张超宽图片布局"].waitForExistence(timeout: 8))
        XCTAssertTrue(tech.isSelected)
        XCTAssertFalse(retry.exists)
    }

    func testHotCategoryTargetsStayAlignedAtAccessibilityXXXL() {
        let app = launchApp(scenario: "hotCategories", additionalArguments: [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        ])
        let hot = app.segmentedControls.buttons["热点"]
        guard hot.waitForExistence(timeout: 10) else { return XCTFail("缺少首页分页") }
        hot.tap()
        let first = app.buttons["hot-topic-row-7"]
        let second = app.buttons["hot-topic-row-8"]
        guard first.waitForExistence(timeout: 8) else { return XCTFail("缺少话题行") }
        XCTAssertTrue(first.isHittable)
        assertMinimumTapTarget(first)
        XCTAssertLessThanOrEqual(first.frame.maxX, app.frame.maxX)
        XCTAssertEqual(first.frame.midX, second.frame.midX, accuracy: 1)
        XCTAssertLessThanOrEqual(first.frame.maxY, second.frame.minY)
        attachScreenshot(named: "fixture-hot-topics-ax")
        first.tap()
        XCTAssertTrue(app.scrollViews["topic-thread-scroll-view"].waitForExistence(timeout: 8))
    }

    func testHorizontalFeedSwipesRestoreTheVisibleSegmentAndKeepTheTabBarIndependent() {
        let app = launchApp(scenario: "hotCategories", disableAnimations: false)
        let recommended = app.scrollViews["home-feed-scroll-view"]
        let hot = app.scrollViews["hot-thread-scroll-view"]
        let topic = app.buttons["hot-topic-row-7"]
        guard recommended.waitForExistence(timeout: 10) else { return XCTFail("缺少推荐列表") }
        for _ in 0..<2 {
            recommended.swipeLeft()
            guard topic.waitForExistence(timeout: 8) else { return XCTFail("水平滑动没有切换到热点") }
            // UIKit retains both scroll containers and their scroll bars.
            // Hidden content must not receive taps or expose any actions.
            XCTAssertTrue(waitForHittable(recommended, expected: false, timeout: 3))
            XCTAssertEqual(recommended.buttons.count, 0)
            XCTAssertFalse(app.buttons["超长昵称、深色模式和辅助功能字号"].exists)
            app.scrollViews["hot-thread-tab-bar"].swipeLeft()
            XCTAssertTrue(topic.isHittable)
            hot.swipeRight()
            XCTAssertTrue(waitForHittable(recommended, expected: true, timeout: 8))
            XCTAssertTrue(topic.waitForNonExistence(timeout: 3))
            XCTAssertTrue(waitForHittable(hot, expected: false, timeout: 3))
            XCTAssertEqual(hot.buttons.count, 0)
            XCTAssertTrue(app.segmentedControls.buttons["推荐"].isSelected)
        }
    }

    func testHotTopicDeduplicatesPagesAndRemovesBlockedForums() {
        let app = launchApp()
        let hot = app.segmentedControls.buttons["热点"]
        XCTAssertTrue(hot.waitForExistence(timeout: 15))
        hot.tap()
        let topic = app.buttons["hot-topic-row-7"]
        XCTAssertTrue(topic.waitForExistence(timeout: 8))
        topic.tap()
        let list = app.scrollViews["topic-thread-scroll-view"]
        XCTAssertTrue(list.waitForExistence(timeout: 8))
        let first = list.buttons["确定性主帖：回复筛选与媒体布局"]
        let second = list.buttons["单张超宽图片布局"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertEqual(list.buttons.matching(identifier: "确定性主帖：回复筛选与媒体布局").count, 1)
        XCTAssertFalse(list.buttons["加载更多"].exists)
        list.buttons["thread-forum-menu-1001"].tap()
        app.buttons["屏蔽测试吧"].tap()
        XCTAssertTrue(first.waitForNonExistence(timeout: 5))
        XCTAssertTrue(second.waitForNonExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(topic.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["确定性主帖：回复筛选与媒体布局"].exists)
        XCTAssertTrue(app.buttons["超长昵称、深色模式和辅助功能字号"].exists)
    }

    func testHomeReselectAtTopRefreshesOnlyAfterReturningFromAnotherTab() {
        let app = launchApp(scenario: "refreshUpdate", disableAnimations: false)
        let first = app.buttons["确定性主帖：回复筛选与媒体布局"]
        let updated = app.buttons["下拉刷新已更新"]
        XCTAssertTrue(first.waitForExistence(timeout: 30))
        rootTab("进吧", in: app).tap()
        XCTAssertTrue(app.textFields["输入吧名"].waitForExistence(timeout: 10))
        rootTab("首页", in: app).tap()
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertFalse(updated.waitForExistence(timeout: 2))
        rootTab("首页", in: app).tap()
        XCTAssertTrue(updated.waitForExistence(timeout: 10))
        XCTAssertTrue(updated.isHittable)
    }

    func testHomeTabAcceptsReselectionAcrossTheWholeButton() {
        let app = launchApp(scenario: "refreshUpdate", disableAnimations: false)
        let first = app.buttons["确定性主帖：回复筛选与媒体布局"]
        let updated = app.buttons["下拉刷新已更新"]
        XCTAssertTrue(first.waitForExistence(timeout: 25))
        let home = rootTab("首页", in: app)
        home.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.32)).tap()
        XCTAssertTrue(updated.waitForExistence(timeout: 10))

        let scroll = app.scrollViews["home-feed-scroll-view"]
        scroll.swipeUp()
        scroll.swipeUp()
        XCTAssertFalse(updated.isHittable)
        home.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.70)).tap()
        XCTAssertTrue(waitForHittable(updated, expected: true, timeout: 8))
    }

    func testHomeTabReselectWithNormalAnimations() {
        let app = launchApp(scenario: "refreshUpdate", disableAnimations: false)
        let scrollView = app.scrollViews["home-feed-scroll-view"]
        XCTAssertTrue(threadRows(in: app).firstMatch.waitForExistence(timeout: 20))
        let homeTabCoordinate = rootTabCoordinate("首页", in: app)
        for cycle in 1...5 {
            scrollView.swipeUp()
            scrollView.swipeUp()
            homeTabCoordinate.tap()
            let refreshedTitle = app.buttons["下拉刷新已更新"]
            XCTAssertTrue(refreshedTitle.waitForExistence(timeout: 5))
            XCTAssertTrue(waitForHittable(refreshedTitle, expected: true, timeout: 5), "第\(cycle)次点击首页后应回到新内容")
            XCTAssertTrue(app.descendants(matching: .any)["home-refresh-animation"].waitForNonExistence(timeout: 5))
            let firstRow = threadRows(in: app).firstMatch
            guard let frame = waitForStableFrame(of: firstRow) else {
                return XCTFail("刷新后的首行位置未稳定")
            }
            let picker = app.segmentedControls.firstMatch
            XCTAssertTrue(picker.waitForExistence(timeout: 5))
            XCTAssertEqual(frame.minY, picker.frame.maxY, accuracy: 24)
        }
    }

    func testHomeTabReselectFromDetailOnlyReturnsToFeed() {
        let app = launchApp(scenario: "refreshUpdate", disableAnimations: false)
        XCTAssertTrue(threadRows(in: app).firstMatch.waitForExistence(timeout: 20))
        let homeTabCoordinate = rootTabCoordinate("首页", in: app)
        openFirstThread(in: app)
        homeTabCoordinate.tap()
        XCTAssertTrue(app.scrollViews["thread-detail-scroll-view"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["首页"].waitForExistence(timeout: 5), "点击首页应退出帖子详情")
        XCTAssertFalse(app.buttons["下拉刷新已更新"].waitForExistence(timeout: 2), "第一次点击只返回列表，不应同时刷新")
        homeTabCoordinate.tap()
        XCTAssertTrue(app.buttons["下拉刷新已更新"].waitForExistence(timeout: 5), "返回列表后再点首页应刷新")
    }

    func testHomeTabReselectDuringInFlightRefreshReturnsToTop() {
        let app = launchApp(
            scenario: "slowHomeRefresh",
            disableAnimations: false
        )
        let firstTitle = app.buttons["确定性主帖：回复筛选与媒体布局"]
        XCTAssertTrue(firstTitle.waitForExistence(timeout: 25))
        let tabCoordinate = rootTabCoordinate("首页", in: app)
        tabCoordinate.tap()
        let indicator = app.descendants(matching: .any)["home-refresh-animation"]
        XCTAssertTrue(indicator.waitForExistence(timeout: 2))
        let scrollView = app.scrollViews["home-feed-scroll-view"]
        scrollView.swipeUp()
        scrollView.swipeUp()
        XCTAssertFalse(firstTitle.isHittable, "应先滚离列表顶部")
        XCTAssertTrue(indicator.exists, "复现必须发生在请求仍未结束时")
        tabCoordinate.tap()
        XCTAssertTrue(waitForHittable(firstTitle, expected: true, timeout: 2), "刷新进行中再点首页，也应返回顶部")
        XCTAssertTrue(app.buttons["下拉刷新已更新"].waitForExistence(timeout: 25))
        XCTAssertTrue(indicator.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["重复的首页刷新请求"].exists, "连续点击应共用进行中的刷新请求")
    }

    func testHomeTabReselectFromSearchOnlyReturnsToFeed() {
        let app = launchApp(scenario: "refreshUpdate", disableAnimations: false)
        XCTAssertTrue(threadRows(in: app).firstMatch.waitForExistence(timeout: 20))
        let homeTabCoordinate = rootTabCoordinate("首页", in: app)
        let searchField = openGlobalSearch(in: app)
        let keyword = "首页刷新"
        let keyboard = app.keyboards.firstMatch
        submitFocusedSearch(searchField, in: app, entering: keyword)
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 8), "提交搜索后键盘仍挡住标签栏")
        let controls = app.descendants(matching: .any)["search-result-controls"]
        XCTAssertTrue(controls.waitForExistence(timeout: 8), "提交关键词后没有出现搜索筛选栏")
        // A row on the Home feed must not satisfy the search result check.
        let results = app.scrollViews["search-results-scroll-view"]
        let firstResult = results.descendants(matching: .any).matching(identifier: "thread-row").firstMatch
        XCTAssertTrue(firstResult.waitForExistence(timeout: 10), "提交关键词后没有出现搜索结果")
        XCTAssertEqual(searchField.value as? String, keyword)
        homeTabCoordinate.tap()
        XCTAssertTrue(app.navigationBars["搜索"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["首页"].exists)
        XCTAssertFalse(app.buttons["下拉刷新已更新"].waitForExistence(timeout: 2))
        homeTabCoordinate.tap()
        XCTAssertTrue(app.buttons["下拉刷新已更新"].waitForExistence(timeout: 5))
    }

    func testHomeToolbarRefreshWorksAfterScrolling() {
        let app = launchApp(scenario: "refreshUpdate")
        XCTAssertTrue(threadRows(in: app).firstMatch.waitForExistence(timeout: 12))
        app.scrollViews["home-feed-scroll-view"].swipeUp()
        app.buttons["home-refresh-button"].tap()
        XCTAssertTrue(app.buttons["下拉刷新已更新"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["下拉刷新已更新"].isHittable)
    }

    func testHomeTabReselectAfterScrollingRefreshesContent() throws {
        let app = launchApp(
            scenario: "refreshUpdate",
            additionalArguments: ["UITEST_RESELECT_REFRESH_HOLD"]
        )

        let firstRow = threadRows(in: app).firstMatch
        XCTAssertTrue(firstRow.waitForExistence(timeout: 45))
        guard waitForStableFrame(of: firstRow) != nil else {
            return XCTFail("首页首行初始布局没有稳定")
        }
        let homeTab = rootTab("首页", in: app)
        XCTAssertTrue(waitForHittable(homeTab, expected: true, timeout: 5))
        let appFrame = app.frame
        let homeTabFrame = homeTab.frame
        let homeTabCoordinate = app.coordinate(withNormalizedOffset: CGVector(
            dx: homeTabFrame.midX / appFrame.width,
            dy: homeTabFrame.midY / appFrame.height
        ))

        app.swipeUp()
        app.swipeUp()
        homeTabCoordinate.tap()

        let refreshAnimation = app.descendants(matching: .any)["home-refresh-animation"]
        XCTAssertTrue(
            refreshAnimation.waitForExistence(timeout: 2),
            "重复点击首页后应通过统一刷新状态机显示顶部动画"
        )
        XCTAssertTrue(app.buttons["下拉刷新已更新"].waitForExistence(timeout: 5))
        // Resolving separate elements can span the end of the ten-second
        // fixture hold. Measure the row and indicator in the same UI frame.
        func frame(_ identifier: String, in node: XCUIElementSnapshot) -> CGRect? {
            if node.identifier == identifier { return node.frame }
            for child in node.children {
                if let rect = frame(identifier, in: child) { return rect }
            }
            return nil
        }
        func heldRowFrame() throws -> CGRect {
            let snapshot = try app.snapshot()
            let row = try XCTUnwrap(frame("thread-row", in: snapshot), "刷新期间首页首行应可见")
            let indicator = try XCTUnwrap(frame("home-refresh-animation", in: snapshot), "刷新保持期间加载符号应可见")
            XCTAssertFalse(row.isEmpty)
            XCTAssertFalse(indicator.isEmpty)
            XCTAssertGreaterThanOrEqual(row.minY, indicator.maxY - 1, "刷新中的内容不能覆盖顶部加载符号")
            return row
        }

        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        _ = try heldRowFrame()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        let laterHeldFrame = try heldRowFrame()

        XCTAssertFalse(app.buttons["确定性主帖：回复筛选与媒体布局"].exists)
        let refreshedFirstRow = threadRows(in: app).firstMatch
        XCTAssertTrue(
            refreshAnimation.waitForNonExistence(timeout: 12),
            "刷新完成后顶部加载动画应收起"
        )
        guard let restoredFrame = waitForStableFrame(of: refreshedFirstRow) else {
            return XCTFail("首页刷新完成后的首行布局没有稳定")
        }
        XCTAssertGreaterThanOrEqual(
            laterHeldFrame.minY - restoredFrame.minY,
            34,
            "刷新成功后，同一首行应随保留的顶部空间一起向上复位"
        )
        XCTAssertLessThanOrEqual(
            laterHeldFrame.minY - restoredFrame.minY,
            48,
            "刷新结束复位不应产生超过设计占位的额外跳动"
        )
    }

    func testHomeTabReselectInterruptsPaginationAndRefreshesImmediately() {
        let app = launchApp(
            scenario: "slowPaginationRefresh",
            additionalArguments: ["UITEST_EXTENDED_REFRESH_ANIMATION"]
        )
        let scrollView = app.scrollViews["home-feed-scroll-view"]
        XCTAssertTrue(scrollView.waitForExistence(timeout: 10))
        XCTAssertTrue(threadRows(in: app).firstMatch.waitForExistence(timeout: 45))

        let loadingMore = app.descendants(matching: .any)["home-pagination-loading"]
        for _ in 0..<8 where loadingMore.exists == false {
            scrollView.swipeUp()
        }
        XCTAssertTrue(
            loadingMore.waitForExistence(timeout: 2),
            "测试必须先确认慢分页请求已开始"
        )

        let homeTab = rootTab("首页", in: app)
        let appFrame = app.frame
        let homeTabFrame = homeTab.frame
        app.coordinate(withNormalizedOffset: CGVector(
            dx: homeTabFrame.midX / appFrame.width,
            dy: homeTabFrame.midY / appFrame.height
        )).tap()

        XCTAssertTrue(
            app.descendants(matching: .any)["home-refresh-animation"]
                .waitForExistence(timeout: 2),
            "分页中重复点击首页也必须立即进入统一刷新状态"
        )
        XCTAssertTrue(
            app.buttons["下拉刷新已更新"].waitForExistence(timeout: 5),
            "首页刷新应取消慢分页并提交新的第一页"
        )
    }

    func testForumInputCanDismissTheKeyboardWithoutEnteringTheForum() {
        let app = launchApp(disableAnimations: false)
        let field = enterForumHubFromHome(app)
        field.tap()
        field.typeText("test")
        let dismiss = app.buttons["forum-input-dismiss-keyboard"]
        XCTAssertTrue(dismiss.waitForExistence(timeout: 6))
        assertMinimumTapTarget(dismiss)
        XCTAssertLessThanOrEqual(field.frame.maxX, dismiss.frame.minX + 1)
        XCTAssertLessThanOrEqual(dismiss.frame.maxX, app.buttons["进入贴吧"].frame.minX + 1)
        dismiss.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 6))
        XCTAssertTrue(dismiss.waitForNonExistence(timeout: 6))
        XCTAssertEqual(field.value as? String, "test")
        rootTab("我的", in: app).tap()
        XCTAssertTrue(app.buttons["登录百度账号"].waitForExistence(timeout: 8))
        rootTab("进吧", in: app).tap()
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        XCTAssertEqual(field.value as? String, "test")
        XCTAssertFalse(dismiss.exists)
    }

    func testForumHubAndMeKeepLoginOutOfHome() {
        let app = launchApp()

        rootTab("进吧", in: app).tap()
        XCTAssertTrue(app.navigationBars["进吧"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.textFields["输入吧名"].exists)

        rootTab("我的", in: app).tap()
        XCTAssertTrue(app.navigationBars["我的"].waitForExistence(timeout: 10))
        let loginButton = app.buttons["登录百度账号"]
        let followedForumsButton = app.buttons["关注的吧"]
        XCTAssertTrue(
            loginButton.waitForExistence(timeout: 5) || followedForumsButton.waitForExistence(timeout: 5)
        )
    }

    func testAccessibleForumManagementKeepsLongNamesAndActionsSeparate() {
        let app = launchApp(additionalArguments: [
            "UITEST_SEED_SCROLLABLE_RECENT_FORUMS",
            "-UIPreferredContentSizeCategoryName",
            "UICTContentSizeCategoryAccessibilityXXXL"
        ], disableAnimations: false)
        rootTab("进吧", in: app).tap()
        let manage = app.buttons["forum-hub-recent-manage"]
        let tiles = app.buttons.matching(identifier: "forum-hub-forum-row")
        let first = tiles.firstMatch
        XCTAssertTrue(manage.waitForExistence(timeout: 8))
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        assertMinimumTapTarget(manage)
        let next = tiles.element(boundBy: 1)
        if next.exists {
            XCTAssertGreaterThanOrEqual(next.frame.minY + 1, first.frame.maxY)
        }
        let firstName = first.label
        XCTAssertTrue(firstName.hasPrefix("进入合成最近贴吧"))
        attachScreenshot(named: "forum-accessible-list")
        manage.tap()
        let done = app.buttons["forum-hub-recent-manage-done"]
        let clear = app.buttons["forum-hub-recent-clear"]
        let remove = app.buttons.matching(identifier: "forum-hub-recent-delete").firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        XCTAssertTrue(remove.waitForExistence(timeout: 8))
        assertMinimumTapTarget(done)
        assertMinimumTapTarget(clear)
        assertMinimumTapTarget(remove)
        XCTAssertLessThanOrEqual(clear.frame.maxX, done.frame.minX + 1)
        let deletedLabel = "删除" + String(firstName.dropFirst(2))
        XCTAssertEqual(remove.label, deletedLabel)
        attachScreenshot(named: "forum-accessible-manage")
        remove.tap()
        let removed = app.buttons.matching(NSPredicate(format: "label == %@", deletedLabel)).firstMatch
        XCTAssertTrue(removed.waitForNonExistence(timeout: 6))
        done.tap()
        XCTAssertTrue(manage.waitForExistence(timeout: 6))
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertNotEqual(first.label, firstName)
        XCTAssertFalse(remove.exists)
    }

    func testForumHubTitleStaysInsideNavigationBarWhileScrolling() {
        let app = launchApp(
            account: "loggedIn",
            additionalArguments: [
                "UITEST_EXTENDED_REFRESH_ANIMATION",
                "UITEST_SEED_SCROLLABLE_RECENT_FORUMS",
                "-UIPreferredContentSizeCategoryName",
                "UICTContentSizeCategoryAccessibilityXXXL"
            ]
        )

        rootTab("进吧", in: app).tap()
        let navigationBar = app.navigationBars["进吧"]
        let title = navigationBar.staticTexts["进吧"]
        let forumList = app.descendants(matching: .any)["forum-hub-list"]
        let forumField = app.textFields["输入吧名"]
        let firstForumRow = app.buttons.matching(identifier: "forum-hub-forum-row").firstMatch
        XCTAssertTrue(navigationBar.waitForExistence(timeout: 10))
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(forumList.waitForExistence(timeout: 5))
        XCTAssertTrue(forumField.waitForExistence(timeout: 5))
        XCTAssertTrue(
            firstForumRow.waitForExistence(timeout: 10),
            "关注贴吧加载完成后才验证下拉刷新"
        )

        let initialFrame = title.frame
        assertNavigationTitle(title, staysInside: navigationBar)

        let pullDelta = min(96 / max(forumList.frame.height, 1), 0.70)
        let refreshStart = forumList.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.20)
        )
        let refreshEnd = forumList.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.20 + pullDelta)
        )
        refreshStart.press(forDuration: 0.1, thenDragTo: refreshEnd)
        let refreshAnimation = app.descendants(matching: .any)[
            "forum-hub-refresh-animation"
        ]
        XCTAssertTrue(refreshAnimation.waitForExistence(timeout: 2))
        assertNavigationTitle(title, staysInside: navigationBar)
        assertRefreshRevealMatchesGroupedBackground(
            in: app,
            scrollContainer: forumList,
            refreshIndicator: refreshAnimation,
            context: "进吧刷新保持态"
        )
        XCTAssertTrue(refreshAnimation.waitForNonExistence(timeout: 8))
        assertNavigationTitle(title, staysInside: navigationBar)

        for _ in 0..<6 {
            forumList.swipeUp()
            assertNavigationTitle(title, staysInside: navigationBar)
        }
        XCTAssertFalse(forumField.isHittable, "测试必须先让进吧列表明确离开顶部")
        for _ in 0..<12 where forumField.isHittable == false {
            forumList.swipeDown()
            assertNavigationTitle(title, staysInside: navigationBar)
        }
        XCTAssertTrue(forumField.isHittable, "滚动验证结束后必须回到进吧页顶部")
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))

        XCTAssertEqual(title.frame.midX, initialFrame.midX, accuracy: 1)
        XCTAssertEqual(title.frame.midY, initialFrame.midY, accuracy: 1)
        attachScreenshot(named: "fixture-forum-hub-inline-title-after-scroll")
    }

    func testFollowedForumTitleAndFirstRowStayVisibleWhileRefreshing() {
        let app = launchApp(
            account: "loggedIn",
            additionalArguments: [
                "UITEST_EXTENDED_REFRESH_ANIMATION",
                "-UIPreferredContentSizeCategoryName",
                "UICTContentSizeCategoryAccessibilityXXXL"
            ]
        )

        rootTab("我的", in: app).tap()
        let entry = app.buttons["关注的吧"]
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        entry.tap()

        let navigationBar = app.navigationBars["关注的吧"]
        let title = navigationBar.staticTexts["关注的吧"]
        let searchField = app.textFields["followed-forum-search-field"]
        let list = app.scrollViews["followed-forum-list"]
        let firstRow = app.buttons.matching(identifier: "followed-forum-row").firstMatch
        XCTAssertTrue(navigationBar.waitForExistence(timeout: 8))
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(searchField.waitForExistence(timeout: 5))
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        XCTAssertTrue(firstRow.waitForExistence(timeout: 8))
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))

        let initialTitleFrame = title.frame
        let initialSearchFrame = searchField.frame
        let initialListFrame = list.frame
        assertNavigationTitle(title, staysInside: navigationBar)
        assertVisible(firstRow, inside: list, context: "关注的吧首行刷新前")

        let appFrame = app.frame
        let firstRowFrame = firstRow.frame
        let startPoint = CGPoint(
            x: firstRowFrame.midX,
            y: firstRowFrame.minY + min(max(firstRowFrame.height * 0.35, 24), 60)
        )
        // Start inside visible row content. On iOS 26 the scroll view's
        // accessibility frame can extend behind fixed navigation/header chrome,
        // where a synthetic drag would not reach the list pan recognizer.
        let endPoint = CGPoint(
            x: startPoint.x,
            y: min(startPoint.y + 120, appFrame.maxY - 32)
        )
        let start = app.coordinate(withNormalizedOffset: CGVector(
            dx: startPoint.x / max(appFrame.width, 1),
            dy: startPoint.y / max(appFrame.height, 1)
        ))
        let end = app.coordinate(withNormalizedOffset: CGVector(
            dx: endPoint.x / max(appFrame.width, 1),
            dy: endPoint.y / max(appFrame.height, 1)
        ))
        start.press(forDuration: 0.1, thenDragTo: end)

        let refresh = app.descendants(matching: .any)["forum-list-refresh-animation"]
        XCTAssertTrue(refresh.waitForExistence(timeout: 2))
        assertNavigationTitle(title, staysInside: navigationBar)
        XCTAssertEqual(searchField.frame.minY, initialSearchFrame.minY, accuracy: 1)
        XCTAssertEqual(searchField.frame.height, initialSearchFrame.height, accuracy: 1)
        let heldRefreshDistance: CGFloat = 44
        XCTAssertEqual(
            list.frame.minY,
            initialListFrame.minY + heldRefreshDistance,
            accuracy: 2,
            "列表只应保留统一的 44pt 刷新空间，不得发生搜索抽屉重排"
        )
        assertVisible(firstRow, inside: list, context: "关注的吧首行刷新保持态")
        assertRefreshRevealMatchesGroupedBackground(
            in: app,
            scrollContainer: list,
            refreshIndicator: refresh,
            context: "关注的吧刷新保持态"
        )
        attachScreenshot(named: "fixture-followed-forums-refresh-stable-title")

        XCTAssertTrue(refresh.waitForNonExistence(timeout: 8))
        assertNavigationTitle(title, staysInside: navigationBar)
        XCTAssertEqual(title.frame.midX, initialTitleFrame.midX, accuracy: 1)
        XCTAssertEqual(title.frame.midY, initialTitleFrame.midY, accuracy: 1)
    }

    private func assertVisible(
        _ element: XCUIElement,
        inside container: XCUIElement,
        context: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(element.exists, "\(context)：元素不存在", file: file, line: line)
        let intersection = container.frame.intersection(element.frame)
        XCTAssertFalse(intersection.isNull, "\(context)：元素不在可视区域", file: file, line: line)
        XCTAssertGreaterThan(
            intersection.height,
            min(20, element.frame.height * 0.5),
            "\(context)：元素被顶部或底部明显裁切",
            file: file,
            line: line
        )
    }

    private func assertRefreshRevealMatchesGroupedBackground(
        in app: XCUIApplication,
        scrollContainer: XCUIElement,
        refreshIndicator: XCUIElement,
        context: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let capturedScreenshot = XCUIScreen.main.screenshot()
        let screenshot = capturedScreenshot.image
        let point = CGPoint(
            x: scrollContainer.frame.minX + 8,
            // Anchor the sample to the real refresh overlay. On iOS 26 a
            // scroll view's accessibility frame can extend behind navigation
            // chrome and is not a reliable visible-surface origin.
            y: refreshIndicator.frame.midY
        )
        guard let actual = screenshotRGB(screenshot, atScreenPoint: point, screenFrame: app.frame) else {
            XCTFail("\(context)：无法读取刷新暴露区像素", file: file, line: line)
            return
        }
        let expectedColor = UIColor.systemGroupedBackground.resolvedColor(
            with: UITraitCollection(userInterfaceStyle: UITraitCollection.current.userInterfaceStyle)
        )
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard expectedColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else {
            XCTFail("\(context)：无法解析语义背景色", file: file, line: line)
            return
        }
        let expected = (
            red: Int((red * 255).rounded()),
            green: Int((green * 255).rounded()),
            blue: Int((blue * 255).rounded())
        )
        let difference = abs(actual.red - expected.red)
            + abs(actual.green - expected.green)
            + abs(actual.blue - expected.blue)
        if difference > 30 {
            let attachment = XCTAttachment(screenshot: capturedScreenshot)
            attachment.name = "\(context)-background-mismatch"
            attachment.lifetime = .keepAlways
            add(attachment)
            print(
                "\(context): scrollFrame=\(scrollContainer.frame), "
                    + "samplePoint=\(point), actual=\(actual), expected=\(expected)"
            )
        }
        XCTAssertLessThanOrEqual(
            difference,
            30,
            "\(context)：刷新暴露区与分组背景不连续，实际 \(actual)，预期 \(expected)",
            file: file,
            line: line
        )
    }

    private func screenshotRGB(
        _ image: UIImage,
        atScreenPoint point: CGPoint,
        screenFrame: CGRect
    ) -> (red: Int, green: Int, blue: Int)? {
        guard let cgImage = image.cgImage,
              screenFrame.width > 0,
              screenFrame.height > 0,
              let data = cgImage.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data) else {
            return nil
        }
        let x = min(max(Int(point.x / screenFrame.width * CGFloat(cgImage.width)), 0), cgImage.width - 1)
        let y = min(max(Int(point.y / screenFrame.height * CGFloat(cgImage.height)), 0), cgImage.height - 1)
        let bytesPerPixel = cgImage.bitsPerPixel / 8
        guard bytesPerPixel >= 3 else { return nil }
        let offset = y * cgImage.bytesPerRow + x * bytesPerPixel
        return (Int(bytes[offset]), Int(bytes[offset + 1]), Int(bytes[offset + 2]))
    }

    func testViewingThreadAddsBrowsingHistoryInMeAndReopensIt() {
        let app = launchApp()
        openFirstThread(in: app)
        XCTAssertTrue(app.buttons["更多"].waitForExistence(timeout: 8))

        let threadBackButton = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(waitForHittable(threadBackButton, expected: true, timeout: 5))
        threadBackButton.tap()
        XCTAssertTrue(rootTab("我的", in: app).waitForExistence(timeout: 8))

        rootTab("我的", in: app).tap()
        let historyEntry = app.buttons["browsing-history-entry"]
        XCTAssertTrue(
            waitForElement(named: "browsing-history-entry", in: app, maxSwipes: 4),
            "小屏设备滚动后应能找到浏览历史入口"
        )
        historyEntry.tap()

        XCTAssertTrue(app.navigationBars["浏览历史"].waitForExistence(timeout: 8))
        let historyRow = app.buttons["browsing-history-row-1001"]
        XCTAssertTrue(historyRow.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["确定性主帖：回复筛选与媒体布局"].exists)

        historyRow.tap()
        XCTAssertTrue(app.buttons["更多"].waitForExistence(timeout: 8))

        middleSwipeRight(in: app)
        XCTAssertTrue(
            app.navigationBars["浏览历史"].waitForExistence(timeout: 5),
            "历史帖子右划只能返回浏览历史"
        )
        middleSwipeRight(in: app)
        XCTAssertTrue(app.navigationBars["我的"].waitForExistence(timeout: 5))
    }

    func testBrowsingHistoryThreadRightSwipeKeepsEveryRouteAcrossRepeatedCycles() {
        let app = launchApp()
        openFirstThread(in: app)
        app.navigationBars.buttons.firstMatch.tap()
        rootTab("我的", in: app).tap()
        XCTAssertTrue(
            waitForElement(named: "browsing-history-entry", in: app, maxSwipes: 4),
            "小屏设备滚动后应能找到浏览历史入口"
        )
        app.buttons["browsing-history-entry"].tap()

        let historyBar = app.navigationBars["浏览历史"]
        let historyRow = app.buttons["browsing-history-row-1001"]
        XCTAssertTrue(historyBar.waitForExistence(timeout: 8))

        for cycle in 1...5 {
            XCTAssertTrue(historyRow.waitForExistence(timeout: 5), "第\(cycle)轮缺少历史帖子")
            historyRow.tap()
            XCTAssertTrue(app.buttons["更多"].waitForExistence(timeout: 8), "第\(cycle)轮未进入帖子")
            middleSwipeRight(in: app)
            XCTAssertTrue(
                historyBar.waitForExistence(timeout: 5),
                "第\(cycle)轮帖子右划必须且只能回到浏览历史"
            )
        }

        middleSwipeRight(in: app)
        XCTAssertTrue(app.navigationBars["我的"].waitForExistence(timeout: 5))
    }

    func testThreadFavoriteAppearsInMeAndReopensIt() {
        let app = launchApp(account: "loggedIn")
        openFirstThread(in: app)

        let favoriteButton = app.buttons["thread-favorite-button"]
        XCTAssertTrue(favoriteButton.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForHittable(favoriteButton, expected: true, timeout: 5))
        favoriteButton.tap()
        let favoriteUpdated = NSPredicate(format: "label == %@", "取消收藏帖子")
        expectation(for: favoriteUpdated, evaluatedWith: favoriteButton)
        waitForExpectations(timeout: 5)

        let threadBackButton = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(waitForHittable(threadBackButton, expected: true, timeout: 5))
        threadBackButton.tap()
        rootTab("我的", in: app).tap()

        let favoritesEntry = app.buttons["thread-favorites-entry"]
        XCTAssertTrue(favoritesEntry.waitForExistence(timeout: 8))
        favoritesEntry.tap()
        XCTAssertTrue(app.navigationBars["帖子收藏"].waitForExistence(timeout: 8))

        let favoriteRow = app.buttons["thread-favorite-row-1001"]
        XCTAssertTrue(favoriteRow.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["确定性主帖：回复筛选与媒体布局"].exists)
        favoriteRow.tap()
        XCTAssertTrue(app.buttons["thread-favorite-button"].waitForExistence(timeout: 8))

        middleSwipeRight(in: app)
        XCTAssertTrue(
            app.navigationBars["帖子收藏"].waitForExistence(timeout: 5),
            "收藏帖子右划只能返回帖子收藏"
        )
        middleSwipeRight(in: app)
        XCTAssertTrue(app.navigationBars["我的"].waitForExistence(timeout: 5))
    }

    func testSavedReadingPositionAutoRestoresAndReturnsToTop() {
        let app = launchApp(
            scenario: "imageGesture",
            account: "loggedIn",
            additionalArguments: [
                "UITEST_SEED_LOCAL_THREAD_LIBRARY",
                "UITEST_SEED_ACCOUNT_COLLECTION"
            ]
        )
        rootTab("我的", in: app).tap()

        let favoritesEntry = app.buttons["thread-favorites-entry"]
        XCTAssertTrue(favoritesEntry.waitForExistence(timeout: 8))
        favoritesEntry.tap()
        XCTAssertTrue(app.buttons["thread-library-manage"].waitForExistence(timeout: 8))
        let favoriteRow = app.buttons["thread-favorite-row-1001"]
        XCTAssertTrue(favoriteRow.waitForExistence(timeout: 8))
        favoriteRow.tap()

        // The saved position restores automatically: the targeted reply is
        // scrolled into view without any manual step.
        let replyText = app.descendants(matching: .any)["thread-reply-text"].firstMatch
        XCTAssertTrue(replyText.waitForExistence(timeout: 8))
        let replyBecameVisible = NSPredicate(format: "hittable == true")
        expectation(for: replyBecameVisible, evaluatedWith: replyText)
        waitForExpectations(timeout: 5)
        // The fixture marks post-ID-targeted loads with this distinct reply
        // body, proving the first request itself carried the saved post ID.
        XCTAssertTrue(
            replyText.label.contains("已定位搜索命中回复") ||
                (replyText.value as? String)?.contains("已定位搜索命中回复") == true
        )
        let restoredReplyMinY = replyText.frame.minY
        RunLoop.current.run(until: Date().addingTimeInterval(1.8))
        XCTAssertEqual(
            replyText.frame.minY,
            restoredReplyMinY,
            accuracy: 4,
            "目标上方的成功图片完成布局后，恢复楼层不能再次漂移"
        )

        let banner = app.otherElements["restored-reading-banner"]
        XCTAssertTrue(banner.exists)
        let returnToTop = app.buttons["restored-reading-return-top"]
        XCTAssertTrue(returnToTop.exists)
        XCTAssertTrue(returnToTop.isHittable)
        returnToTop.tap()

        let mainText = app.descendants(matching: .any)["thread-main-text"].firstMatch
        XCTAssertTrue(mainText.waitForExistence(timeout: 8))
        let mainBecameVisible = NSPredicate(format: "hittable == true")
        expectation(for: mainBecameVisible, evaluatedWith: mainText)
        waitForExpectations(timeout: 5)
        XCTAssertFalse(banner.exists)
    }

    func testSavedReadingBannerFitsLargestTextAndReturnsToTop() {
        let app = launchApp(
            scenario: "imageGesture",
            additionalArguments: [
                "UITEST_SEED_LOCAL_THREAD_LIBRARY",
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
            ]
        )
        openFirstThread(in: app)
        let banner = app.otherElements["restored-reading-banner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 8))
        XCTAssertEqual(banner.value as? String, "2楼")
        let button = app.buttons["restored-reading-return-top"]
        XCTAssertEqual(button.label, "回到顶部")
        assertMinimumTapTarget(button)
        XCTAssertTrue(app.frame.insetBy(dx: -1, dy: -1).contains(banner.frame))
        XCTAssertTrue(button.isHittable)
        attachScreenshot(named: "fixture-reading-banner-largest")
        let author = app.buttons.matching(identifier: "thread-user-button-2").firstMatch
        XCTAssertTrue(author.isHittable)
        XCTAssertLessThanOrEqual(author.frame.maxY, banner.frame.minY, "提示不应遮住目标回复的作者")
        button.tap()
        XCTAssertTrue(banner.waitForNonExistence(timeout: 5))
        let main = app.descendants(matching: .any).matching(identifier: "thread-main-text").firstMatch
        XCTAssertTrue(waitForHittable(main, expected: true, timeout: 8))
    }

    private func reopenThreadAfterScrolling(_ swipes: Int) -> (XCUIApplication, XCUIElement) {
        let app = launchApp(scenario: "readingPosition")
        openFirstThread(in: app)

        let scrollView = app.scrollViews["thread-detail-scroll-view"]
        XCTAssertTrue(scrollView.waitForExistence(timeout: 8))
        for _ in 0..<swipes {
            scrollView.swipeUp(velocity: .fast)
        }

        let backButton = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(waitForHittable(backButton, expected: true, timeout: 5))
        backButton.tap()
        XCTAssertTrue(threadRows(in: app).firstMatch.waitForExistence(timeout: 8))

        openFirstThread(in: app)
        let restoredBanner = app.otherElements["restored-reading-banner"]
        XCTAssertTrue(
            restoredBanner.waitForExistence(timeout: 8),
            "实际滚动后再次进入同帖时应恢复最近阅读位置"
        )
        return (app, restoredBanner)
    }

    func testSavedReadingBannerExpiresWithoutReturningToTop() throws {
        let (app, banner) = reopenThreadAfterScrolling(2)
        let floorText = try XCTUnwrap(banner.value as? String)
        let floor = try XCTUnwrap(Int(floorText.prefix(while: \.isNumber)))
        XCTAssertGreaterThan(floor, 1)
        assertReadingPositionAfterTimeout(app, banner: banner, postID: 4_000 + floor - 2, sample: "regular")
    }

    func testSavedReadingBannerClearsReplyBarAndHidesOnScroll() {
        let app = launchApp(
            scenario: "imageGesture",
            account: "loggedIn",
            additionalArguments: ["UITEST_SEED_LOCAL_THREAD_LIBRARY", "UITEST_RESET_CONTENT_SUBMISSION"]
        )
        openFirstThread(in: app)
        let banner = app.otherElements["restored-reading-banner"]
        let entry = app.buttons["thread-compose-reply-button"]
        XCTAssertTrue(banner.waitForExistence(timeout: 8))
        XCTAssertTrue(entry.isHittable)
        XCTAssertLessThanOrEqual(banner.frame.maxY, entry.frame.minY, "提示不能挡住回复按钮")
        attachScreenshot(named: "fixture-reading-banner-reply")
        app.scrollViews["thread-detail-scroll-view"].swipeDown()
        XCTAssertTrue(banner.waitForNonExistence(timeout: 3))
        XCTAssertTrue(entry.isHittable)
    }

    func testSavedReadingBannerExpiresAtEndOfThread() {
        let app = launchApp(
            scenario: "imageGesture",
            additionalArguments: ["UITEST_SEED_LOCAL_THREAD_LIBRARY"]
        )
        openFirstThread(in: app)
        let banner = app.otherElements["restored-reading-banner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 8))
        XCTAssertEqual(banner.value as? String, "2楼")
        assertReadingPositionAfterTimeout(app, banner: banner, postID: 2002, sample: "last")
    }

    private func assertReadingPositionAfterTimeout(
        _ app: XCUIApplication, banner: XCUIElement, postID: Int, sample: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        // Track the same row. The first accessible text can change as the
        // lazy stack mounts rows outside the visible portion of a thread.
        let button = app.buttons["restored-reading-return-top"]
        assertMinimumTapTarget(button, file: file, line: line)
        XCTAssertTrue(button.isHittable, file: file, line: line)
        let bannerTop = banner.frame.minY
        let header = app.descendants(matching: .any)["thread-like-button-\(postID)"]
        XCTAssertTrue(waitForHittable(header, expected: true, timeout: 5), file: file, line: line)
        let restoredMinY = header.frame.minY
        XCTAssertLessThanOrEqual(header.frame.maxY, bannerTop, "提示不应盖住目标楼层", file: file, line: line)
        attachScreenshot(named: "fixture-reading-banner-\(sample)")
        XCTAssertTrue(banner.waitForNonExistence(timeout: 13), file: file, line: line)
        XCTAssertFalse(button.exists, file: file, line: line)
        XCTAssertTrue(header.isHittable, file: file, line: line)
        attachScreenshot(named: "fixture-reading-hidden-\(sample)")
        XCTAssertEqual(header.frame.minY, restoredMinY, accuracy: 4, file: file, line: line)
    }

    func testScrollingThreadRecordsAndRestoresReadingPosition() {
        let (app, restoredBanner) = reopenThreadAfterScrolling(5)
        XCTAssertFalse(
            (restoredBanner.value as? String)?.isEmpty ?? true,
            "恢复提示必须携带已保存的具体楼层"
        )
        let returnToTop = app.buttons["restored-reading-return-top"]
        XCTAssertTrue(returnToTop.isHittable)
        assertMinimumTapTarget(returnToTop)
        returnToTop.tap()
        XCTAssertTrue(restoredBanner.waitForNonExistence(timeout: 5))
        let post = app.descendants(matching: .any).matching(identifier: "thread-main-text").firstMatch
        XCTAssertTrue(waitForHittable(post, expected: true, timeout: 8))
    }

    func testThreadVerticalScrollFrameProbe() {
        runThreadVerticalScrollFrameProbe(variant: "mixed")
    }

    func testThreadVerticalScrollFrameProbeTextOnly() {
        runThreadVerticalScrollFrameProbe(variant: "text")
    }

    func testThreadVerticalScrollFrameProbeEmoticonsOnly() {
        runThreadVerticalScrollFrameProbe(variant: "emoticons")
    }

    func testThreadVerticalScrollFrameProbeImagesOnly() {
        runThreadVerticalScrollFrameProbe(variant: "images")
    }

    func testThreadVerticalScrollFrameProbeProductionMixed() {
        runThreadVerticalScrollFrameProbe(variant: "production")
    }

    private func runThreadVerticalScrollFrameProbe(variant: String) {
        let app = launchApp(
            scenario: "scrollPerformance",
            additionalArguments: ["UITEST_SCROLL_FRAME_PROBE"],
            additionalEnvironment: ["TIEBAPURE_SCROLL_FIXTURE_VARIANT": variant],
            disableAnimations: false
        )
        openFirstThread(in: app)

        let scrollView = app.scrollViews["thread-detail-scroll-view"]
        XCTAssertTrue(scrollView.waitForExistence(timeout: 8))
        for _ in 0..<8 {
            scrollView.swipeUp(velocity: .fast)
        }
        for _ in 0..<8 {
            scrollView.swipeDown(velocity: .fast)
        }
        Thread.sleep(forTimeInterval: 0.8)
    }

    func testBrowsingHistorySearchAndBatchDeleteManageVisibleRecords() {
        let app = launchApp(additionalArguments: ["UITEST_SEED_LOCAL_THREAD_MANAGEMENT"])
        rootTab("我的", in: app).tap()
        XCTAssertTrue(waitForElement(named: "browsing-history-entry", in: app, maxSwipes: 4))
        app.buttons["browsing-history-entry"].tap()

        XCTAssertTrue(app.descendants(matching: .any)["browsing-history-row-1001"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["browsing-history-row-1004"].exists)
        let searchField = app.searchFields.firstMatch
        XCTAssertTrue(searchField.waitForExistence(timeout: 5))
        searchField.tap()
        searchField.typeText("无障碍")
        XCTAssertTrue(app.descendants(matching: .any)["browsing-history-row-1002"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["browsing-history-row-1004"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["browsing-history-row-1001"].exists)

        app.terminate()
        let batchApp = launchApp(additionalArguments: ["UITEST_SEED_LOCAL_THREAD_MANAGEMENT"])
        rootTab("我的", in: batchApp).tap()
        XCTAssertTrue(waitForElement(named: "browsing-history-entry", in: batchApp, maxSwipes: 4))
        batchApp.buttons["browsing-history-entry"].tap()

        let editButton = batchApp.buttons["browsing-history-edit"]
        XCTAssertTrue(editButton.waitForExistence(timeout: 5))
        editButton.tap()
        batchApp.buttons["browsing-history-select-all"].tap()
        XCTAssertTrue(batchApp.staticTexts["已选 4 项"].waitForExistence(timeout: 5))
        batchApp.buttons["browsing-history-delete-selected"].tap()
        XCTAssertTrue(batchApp.buttons["删除"].waitForExistence(timeout: 5))
        batchApp.buttons["删除"].tap()
        XCTAssertTrue(batchApp.descendants(matching: .any)["browsing-history-empty"].waitForExistence(timeout: 5))
        XCTAssertFalse(batchApp.descendants(matching: .any)["browsing-history-row-1001"].exists)
    }

    func testThreadFavoritesFilterBatchDeleteKeepsHiddenFavorites() {
        let app = launchApp(
            account: "loggedIn",
            additionalArguments: [
                "UITEST_SEED_LOCAL_THREAD_MANAGEMENT",
                "UITEST_SEED_ACCOUNT_COLLECTION_MANY"
            ]
        )
        rootTab("我的", in: app).tap()
        let favoritesEntry = app.buttons["thread-favorites-entry"]
        XCTAssertTrue(favoritesEntry.waitForExistence(timeout: 8))
        favoritesEntry.tap()

        XCTAssertTrue(app.descendants(matching: .any)["thread-favorite-row-1001"].waitForExistence(timeout: 8))
        let filter = app.segmentedControls["thread-favorites-progress-filter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 5))
        filter.buttons["无进度"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["thread-favorite-row-1002"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["thread-favorite-row-1004"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["thread-favorite-row-1001"].exists)

        app.buttons["thread-favorites-edit"].tap()
        app.buttons["thread-favorites-select-all"].tap()
        XCTAssertTrue(app.staticTexts["已选 2 项"].waitForExistence(timeout: 5))
        app.buttons["thread-favorites-delete-selected"].tap()
        XCTAssertTrue(app.buttons["删除"].waitForExistence(timeout: 5))
        app.buttons["删除"].tap()

        filter.buttons["全部"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["thread-favorite-row-1001"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["thread-favorite-row-1003"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["thread-favorite-row-1002"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["thread-favorite-row-1004"].exists)
    }

    private func openAccountLoginFixture(
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> XCUIElement? {
        rootTab("我的", in: app).tap()
        let login = app.buttons["登录百度账号"]
        guard login.waitForExistence(timeout: 8) else {
            XCTFail("缺少登录入口", file: file, line: line)
            return nil
        }
        login.tap()

        let account = app.segmentedControls.buttons["账号登录"]
        guard account.waitForExistence(timeout: 8), account.isSelected else {
            XCTFail("登录面板应默认选中账号登录", file: file, line: line)
            return nil
        }

        // On a fresh simulator WebKit starts a process and installs fixture
        // cookies before loading the local page. Only that first load gets
        // a separate deadline. Retries still use the normal interaction limit.
        let action = app.links["跳过设置密码"]
        guard waitForHittable(action, expected: true, timeout: 20) else {
            XCTFail("账号登录面板已打开，但 WebKit 登录样本无法点击", file: file, line: line)
            return nil
        }
        return action
    }

    func testFailedValidationCanRestartLoginInTheSameSheet() {
        let app = launchApp(
            scenario: "loginFailureOnce",
            additionalArguments: ["UITEST_LOGIN_REDIRECT_FIXTURE"]
        )
        guard let skipPassword = openAccountLoginFixture(in: app) else { return }
        skipPassword.tap()
        let alert = app.alerts["登录失败"]
        XCTAssertTrue(alert.waitForExistence(timeout: 8))
        let retry = alert.buttons["重新登录"]
        guard retry.waitForExistence(timeout: 3) else { return XCTFail("登录校验失败后无法重新开始") }
        retry.tap()

        guard skipPassword.waitForExistence(timeout: 8) else { return XCTFail("未重新创建登录页面") }
        skipPassword.tap()
        XCTAssertTrue(app.buttons["me-user-profile-button"].waitForExistence(timeout: 8))
        XCTAssertFalse(alert.exists)
    }

    private func assertScanTargetIsVisible(_ target: XCUIElement, in app: XCUIApplication) {
        // Match the size and desktop alignment of the website's card in the
        // fixture. A tap must never be needed to scroll the code into view.
        let frame = target.frame
        XCTAssertTrue(target.isHittable)
        XCTAssertGreaterThanOrEqual(frame.width, 120)
        XCTAssertGreaterThanOrEqual(frame.height, 120)
        XCTAssertTrue(app.webViews.firstMatch.frame.contains(frame))
    }

    func testQRLoginHeaderFitsAtAccessibilityXXXL() {
        let app = launchApp(additionalArguments: [
            "UITEST_LOGIN_REDIRECT_FIXTURE",
            "-UIPreferredContentSizeCategoryName",
            "UICTContentSizeCategoryAccessibilityXXXL"
        ])
        rootTab("我的", in: app).tap()
        app.buttons["登录百度账号"].tap()
        let scan = app.segmentedControls.buttons["扫码登录"]
        guard scan.waitForExistence(timeout: 8) else { return XCTFail("缺少扫码登录选项") }
        scan.tap()
        let confirm = app.buttons["模拟扫码确认"]
        guard confirm.waitForExistence(timeout: 8) else { return XCTFail("未打开扫码页") }
        let refresh = app.buttons["刷新二维码"]
        XCTAssertTrue(refresh.isHittable)
        assertMinimumTapTarget(refresh)
        XCTAssertLessThanOrEqual(refresh.frame.height, 48)
        XCTAssertLessThanOrEqual(scan.frame.maxX, refresh.frame.minX)
        XCTAssertEqual(scan.frame.midY, refresh.frame.midY, accuracy: 2)
        assertScanTargetIsVisible(confirm, in: app)
        attachScreenshot(named: "fixture-qr-header-ax")
    }

    func testCompactQRLoginCanFallBackToAccountAfterValidationFailure() {
        let app = launchApp(
            scenario: "loginFailureOnce",
            additionalArguments: ["UITEST_LOGIN_REDIRECT_FIXTURE"]
        )
        rootTab("我的", in: app).tap()
        app.buttons["登录百度账号"].tap()
        let scan = app.segmentedControls.buttons["扫码登录"]
        guard scan.waitForExistence(timeout: 8) else { return XCTFail("缺少扫码选项") }
        scan.tap()
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        let refresh = app.buttons["刷新二维码"]
        guard refresh.waitForExistence(timeout: 8) else { return XCTFail("横屏下应能刷新") }
        refresh.tap()
        let confirm = app.buttons["模拟扫码确认"]
        guard confirm.waitForExistence(timeout: 8) else { return XCTFail("未打开扫码页") }
        assertScanTargetIsVisible(confirm, in: app)
        confirm.tap()
        let fallback = app.alerts["登录失败"].buttons["改用账号登录"]
        guard fallback.waitForExistence(timeout: 8) else { return XCTFail("没有切换登录方式的操作") }
        fallback.tap()
        let account = app.links["跳过设置密码"]
        guard account.waitForExistence(timeout: 8) else { return XCTFail("未切回账号登录") }
        XCTAssertFalse(refresh.exists)
        account.tap()
        XCTAssertTrue(app.buttons["me-user-profile-button"].waitForExistence(timeout: 8))
    }

    func testQRLoginCanRefreshSwitchMethodsAndRetryValidation() {
        let app = launchApp(
            scenario: "loginFailureOnce",
            additionalArguments: ["UITEST_LOGIN_REDIRECT_FIXTURE"]
        )
        guard let account = openAccountLoginFixture(in: app) else { return }
        let qr = app.buttons["模拟扫码确认"]
        XCTAssertFalse(app.buttons["刷新二维码"].exists)
        app.segmentedControls.buttons["扫码登录"].tap()
        guard qr.waitForExistence(timeout: 8) else { return XCTFail("未打开扫码页") }
        assertScanTargetIsVisible(qr, in: app)
        XCTAssertFalse(account.exists)
        app.segmentedControls.buttons["账号登录"].tap()
        guard account.waitForExistence(timeout: 8) else { return XCTFail("未能返回账号登录") }
        XCTAssertFalse(qr.exists)
        app.segmentedControls.buttons["扫码登录"].tap()
        app.buttons["刷新二维码"].tap()
        guard qr.waitForExistence(timeout: 8) else { return XCTFail("刷新后未打开扫码页") }
        qr.tap()
        let retry = app.alerts["登录失败"].buttons["重新登录"]
        guard retry.waitForExistence(timeout: 8) else { return XCTFail("缺少验证失败重试入口") }
        XCTAssertTrue(app.alerts["登录失败"].buttons["改用账号登录"].exists)
        retry.tap()
        guard qr.waitForExistence(timeout: 8) else { return XCTFail("重试应保留扫码方式") }
        qr.tap()
        XCTAssertTrue(app.buttons["me-user-profile-button"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.alerts["登录失败"].exists)
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testVerifiedLoginSkipPasswordStaysInAppAndPublishesAccount() {
        let app = launchApp(additionalArguments: ["UITEST_LOGIN_REDIRECT_FIXTURE"])

        guard let skipPassword = openAccountLoginFixture(in: app) else { return }
        XCTAssertFalse(app.alerts["登录失败"].exists)
        skipPassword.tap()

        let account = app.buttons["me-user-profile-button"]
        XCTAssertTrue(account.waitForExistence(timeout: 8))
        XCTAssertEqual(account.label, "查看模拟登录用户的用户主页")
        let loginNavigationBar = app.navigationBars["登录百度账号"]
        let dismissed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: loginNavigationBar
        )
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 5), .completed)
        XCTAssertFalse(app.alerts["登录失败"].exists)
        XCTAssertTrue(app.state == .runningForeground)
    }

    func testSearchResultRoutesToMatchedReply() {
        let app = launchApp(additionalArguments: ["UITEST_READING_REPLY_SORT_DESCENDING"])

        let searchField = openGlobalSearch(in: app)
        searchField.typeText("iPhone")
        searchField.typeText("\n")

        XCTAssertTrue(app.navigationBars["搜索"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.segmentedControls.buttons["全部"].waitForExistence(timeout: 10))
        let firstResult = threadRows(in: app).firstMatch
        XCTAssertTrue(firstResult.waitForExistence(timeout: 10))
        app.descendants(matching: .any).matching(identifier: "thread-open-area").firstMatch.tap()
        let ascendingSort = app.buttons["thread-reply-sort-0"]
        XCTAssertTrue(ascendingSort.waitForExistence(timeout: 8))
        XCTAssertEqual(
            ascendingSort.value as? String,
            "已选择",
            "搜索回复携带 postID 时必须覆盖倒序默认值，使用可确定定位的正序"
        )
        XCTAssertTrue(waitForLabelContaining("已定位搜索命中回复", in: app, maxSwipes: 10))
    }

    func testSingleSearchResultStartsDirectlyUnderTheFilters() {
        let app = launchApp()
        let field = openGlobalSearch(in: app)
        field.typeText("pixel\n")
        assertFirstSearchRowFollowsControls(in: app)
    }

    private func assertFirstSearchRowFollowsControls(in app: XCUIApplication) {
        let controls = app.descendants(matching: .any)["search-result-controls"]
        let results = app.scrollViews["search-results-scroll-view"]
        let first = results.descendants(matching: .any).matching(identifier: "thread-row").firstMatch
        XCTAssertTrue(controls.waitForExistence(timeout: 8))
        guard let frame = waitForStableFrame(of: first) else { return XCTFail("首条搜索结果没有出现") }
        let gap = frame.minY - controls.frame.maxY
        XCTAssertGreaterThanOrEqual(gap, -1, "首条结果不能盖住筛选栏")
        XCTAssertLessThan(gap, 24, "少量结果也应从顶部开始排列")
    }

    func testSearchBackButtonDismissesFocusedSearchInOneStepAndHistoryPersists() {
        let app = launchApp()
        let searchField = openGlobalSearch(in: app)
        searchField.typeText("history-test")
        searchField.typeText("\n")
        XCTAssertTrue(threadRows(in: app).firstMatch.waitForExistence(timeout: 8))

        let backButton = app.navigationBars["搜索"].buttons.firstMatch
        XCTAssertTrue(waitForHittable(backButton, expected: true, timeout: 5))
        backButton.tap()

        XCTAssertTrue(app.navigationBars["首页"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["搜索"].exists)

        let reopenedField = openGlobalSearch(in: app)
        XCTAssertTrue(reopenedField.exists)
        let historyItem = app.buttons["search-history-item-0"]
        XCTAssertTrue(historyItem.waitForExistence(timeout: 5))
        XCTAssertTrue(historyItem.label.contains("history-test"))
        XCTAssertTrue(app.buttons["search-history-clear-all"].exists)
    }

    func testSearchUsesSystemBackSwipeToPreviousPage() {
        let app = launchApp()
        _ = openGlobalSearch(in: app)
        let searchNavigationBar = app.navigationBars["搜索"]

        middleSwipeRight(in: app)

        let dismissed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: searchNavigationBar
        )
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 5), .completed)
        XCTAssertTrue(app.navigationBars["首页"].exists)
        XCTAssertTrue(rootTab("首页", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(rootTab("进吧", in: app).exists)
        XCTAssertTrue(rootTab("我的", in: app).exists)
    }

    func testRootTabsRestoreAfterReturningFromFollowedUserProfileAndThread() {
        let app = launchApp(account: "loggedIn")
        openFirstThread(in: app)

        let userButton = app.buttons["thread-main-user-button"]
        XCTAssertTrue(userButton.waitForExistence(timeout: 8))
        userButton.tap()
        XCTAssertTrue(app.descendants(matching: .any)["user-profile-screen"].waitForExistence(timeout: 8))

        let followButton = app.buttons["user-profile-follow-button"]
        XCTAssertTrue(followButton.waitForExistence(timeout: 5))
        followButton.tap()
        let followed = NSPredicate(format: "label == %@", "取消关注")
        expectation(for: followed, evaluatedWith: followButton)
        waitForExpectations(timeout: 5)

        let profileNavigationBar = app.navigationBars["用户主页"]
        XCTAssertTrue(profileNavigationBar.waitForExistence(timeout: 5))
        let profileBackButton = profileNavigationBar.buttons.element(boundBy: 0)
        XCTAssertTrue(waitForHittable(profileBackButton, expected: true, timeout: 5))
        profileBackButton.tap()
        XCTAssertTrue(app.buttons["更多"].waitForExistence(timeout: 5))

        middleSwipeRight(in: app)
        XCTAssertTrue(app.navigationBars["首页"].waitForExistence(timeout: 5))
        XCTAssertTrue(rootTab("首页", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(rootTab("进吧", in: app).exists)
        XCTAssertTrue(rootTab("我的", in: app).exists)
    }

    func testThreadDetailUsesSystemBackSwipeToPreviousPage() {
        let app = launchApp()
        openFirstThread(in: app)
        let detailMarker = app.buttons["更多"]
        XCTAssertTrue(detailMarker.exists)

        middleSwipeRight(in: app)

        let dismissed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: detailMarker
        )
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 5), .completed)
        XCTAssertTrue(app.navigationBars["首页"].exists)
        XCTAssertTrue(rootTab("首页", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(rootTab("进吧", in: app).exists)
        XCTAssertTrue(rootTab("我的", in: app).exists)
    }

    func testPreIOS26NavigationRemainsResponsiveWithoutRecognizerOverride() throws {
        guard #unavailable(iOS 26.0) else {
            throw XCTSkip("iOS 26 uses the native content-pop recognizer")
        }

        let app = launchApp()
        openFirstThread(in: app)
        XCTAssertTrue(app.buttons["更多"].exists)

        let backButton = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(waitForHittable(backButton, expected: true, timeout: 5))
        backButton.tap()
        XCTAssertTrue(app.navigationBars["首页"].waitForExistence(timeout: 5))

        openFirstThread(in: app)
        XCTAssertTrue(app.buttons["更多"].waitForExistence(timeout: 5))
    }

    func testThreadShortRightDragCancelsWithoutChangingRoute() {
        let app = launchApp()
        openFirstThread(in: app)

        let detailMarker = app.buttons["更多"]
        XCTAssertTrue(detailMarker.waitForExistence(timeout: 8))
        let startX: CGFloat
        let endX: CGFloat
        if #available(iOS 26.0, *) {
            startX = 0.45
            endX = 0.55
        } else {
            startX = 0.01
            endX = 0.08
        }
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: startX, dy: 0.38))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: endX, dy: 0.38))
        start.press(
            forDuration: 0.1,
            thenDragTo: end,
            withVelocity: 100,
            thenHoldForDuration: 0.1
        )

        XCTAssertTrue(
            detailMarker.waitForExistence(timeout: 3),
            "未达到完成阈值的右划必须回弹并留在帖子页"
        )
        XCTAssertFalse(app.navigationBars["首页"].exists)

        middleSwipeRight(in: app)
        XCTAssertTrue(app.navigationBars["首页"].waitForExistence(timeout: 5))
    }

    func testUserProfileMiddleRightSwipeReturnsOnlyOneLevelToThread() {
        let app = launchApp()
        openFirstThread(in: app)

        let userButton = app.buttons["thread-main-user-button"]
        XCTAssertTrue(userButton.waitForExistence(timeout: 8))
        userButton.tap()

        let profileScreen = app.descendants(matching: .any)["user-profile-screen"]
        XCTAssertTrue(profileScreen.waitForExistence(timeout: 8))
        middleSwipeRight(in: app)

        let profileDismissed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: profileScreen
        )
        XCTAssertEqual(XCTWaiter.wait(for: [profileDismissed], timeout: 5), .completed)
        attachScreenshot(named: "fixture-thread-after-profile-right-swipe")
        XCTAssertTrue(
            app.descendants(matching: .any)["thread-favorite-button"].waitForExistence(timeout: 5),
            "从用户主页右划后应回到帖子，而不是越过帖子直接回首页。当前层级：\n\(app.debugDescription)"
        )

        middleSwipeRight(in: app)
        XCTAssertTrue(app.navigationBars["首页"].waitForExistence(timeout: 5))
    }

    func testHomeThreadForumThreadBackReturnsToForum() {
        let app = launchApp()
        openFirstThread(in: app)

        let forumButton = app.navigationBars.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "测试吧")
        ).firstMatch
        XCTAssertTrue(forumButton.waitForExistence(timeout: 8))
        forumButton.tap()

        let forumScrollView = app.scrollViews["forum-threads-scroll-view"]
        XCTAssertTrue(forumScrollView.waitForExistence(timeout: 10))
        let forumThreadB = app.descendants(matching: .any)
            .matching(identifier: "thread-open-area")
            .element(boundBy: 1)
        XCTAssertTrue(forumThreadB.waitForExistence(timeout: 8))
        forumThreadB.tap()

        let threadDetail = app.scrollViews["thread-detail-scroll-view"]
        XCTAssertTrue(threadDetail.waitForExistence(timeout: 8))
        let backButton = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        backButton.tap()

        XCTAssertTrue(
            threadDetail.waitForNonExistence(timeout: 5),
            "返回帖子 B 后详情页应关闭，不能直接显示帖子 A"
        )
        XCTAssertTrue(
            forumScrollView.waitForExistence(timeout: 5),
            "返回帖子 B 后应保留所属贴吧列表"
        )
        XCTAssertFalse(app.navigationBars["首页"].exists)
    }

    private func assertProfileSwipeReturnsToThread(
        _ profile: XCUIElement, in app: XCUIApplication, iteration: Int,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        // A single accessibility snapshot can take over five seconds on
        // a busy simulator. Wait for both route markers after ONE gesture.
        XCTAssertTrue(
            profile.waitForNonExistence(timeout: 15),
            "第\(iteration + 1)次返回时用户主页没有关闭", file: file, line: line
        )
        let favorite = app.buttons["thread-favorite-button"]
        XCTAssertTrue(
            waitForHittable(favorite, expected: true, timeout: 12),
            "第\(iteration + 1)次返回后应仍在可操作的帖子详情页", file: file, line: line
        )
    }

    func testRepeatedUserProfileRightSwipesNeverSkipTheThread() {
        let app = launchApp()
        openFirstThread(in: app)

        for iteration in 0..<6 {
            let userButton = app.buttons["thread-main-user-button"]
            XCTAssertTrue(userButton.waitForExistence(timeout: 8))
            userButton.tap()

            let profileScreen = app.descendants(matching: .any)["user-profile-screen"]
            XCTAssertTrue(profileScreen.waitForExistence(timeout: 8))
            middleSwipeRight(in: app)

            assertProfileSwipeReturnsToThread(profileScreen, in: app, iteration: iteration)
            XCTAssertFalse(app.navigationBars["首页"].exists)
        }
    }

    func testUserProfileThreadRightSwipeReturnsOnlyToUserProfile() {
        let app = launchApp()
        openFirstThread(in: app)

        let originalThreadMarker = app.descendants(matching: .any)["thread-favorite-button"]
        let userButton = app.buttons["thread-main-user-button"]
        XCTAssertTrue(userButton.waitForExistence(timeout: 8))
        userButton.tap()

        let profileScreen = app.descendants(matching: .any)["user-profile-screen"]
        XCTAssertTrue(profileScreen.waitForExistence(timeout: 8))
        let profileThread = app.buttons["user-profile-thread-row-1002"]
        XCTAssertTrue(profileThread.waitForExistence(timeout: 8))
        XCTAssertTrue(scrollToHittable(profileThread, in: app.scrollViews["user-profile-screen"]))
        profileThread.tap()
        let profileCoveredByThread = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: profileScreen
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [profileCoveredByThread], timeout: 8),
            .completed,
            "点击用户主页帖子后应进入帖子详情"
        )

        middleSwipeRight(in: app, y: 0.2)
        XCTAssertTrue(
            profileScreen.waitForExistence(timeout: 5),
            "用户主页中的帖子右划只能返回用户主页，不能越过用户主页"
        )

        middleSwipeRight(in: app)
        XCTAssertTrue(originalThreadMarker.waitForExistence(timeout: 5))
    }

    func testUserProfileSourceThreadReturnsToExistingThreadWithoutDuplicatePush() {
        let app = launchApp()
        openFirstThread(in: app)

        let userButton = app.buttons["thread-main-user-button"]
        XCTAssertTrue(userButton.waitForExistence(timeout: 8))
        userButton.tap()

        let profileScreen = app.descendants(matching: .any)["user-profile-screen"]
        XCTAssertTrue(profileScreen.waitForExistence(timeout: 8))
        let sourceThread = app.buttons["user-profile-thread-row-1001"]
        XCTAssertTrue(sourceThread.waitForExistence(timeout: 8))
        XCTAssertTrue(scrollToHittable(sourceThread, in: app.scrollViews["user-profile-screen"]))
        sourceThread.tap()

        let profileDismissed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: profileScreen
        )
        XCTAssertEqual(XCTWaiter.wait(for: [profileDismissed], timeout: 8), .completed)
        middleSwipeRight(in: app, y: 0.2)
        XCTAssertTrue(
            app.navigationBars["首页"].waitForExistence(timeout: 5),
            "来源帖子不应被重复压入导航栈"
        )
    }

    func testSearchUserProfileRightSwipeReturnsOnlyToSearch() {
        let app = launchApp()
        let searchField = openGlobalSearch(in: app)
        searchField.typeText("iPhone")
        searchField.typeText("\n")

        let result = threadRows(in: app).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        let userButton = app.buttons
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "feed-user-button-"))
            .firstMatch
        XCTAssertTrue(userButton.waitForExistence(timeout: 8))
        XCTAssertTrue(scrollToHittable(userButton, in: app.scrollViews.firstMatch))
        userButton.tap()

        let profileScreen = app.descendants(matching: .any)["user-profile-screen"]
        XCTAssertTrue(profileScreen.waitForExistence(timeout: 8))
        middleSwipeRight(in: app)
        XCTAssertTrue(
            app.navigationBars["搜索"].waitForExistence(timeout: 5),
            "搜索结果用户主页右划只能返回搜索结果"
        )
        XCTAssertTrue(result.exists)

        middleSwipeRight(in: app)
        XCTAssertTrue(app.navigationBars["首页"].waitForExistence(timeout: 5))
    }

    func testForumUserProfileRightSwipeReturnsOnlyToForum() {
        let app = launchApp()
        openTestForumFromHome(app)
        let userButton = app.buttons
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "feed-user-button-"))
            .firstMatch
        XCTAssertTrue(userButton.waitForExistence(timeout: 10))
        userButton.tap()

        let profileScreen = app.descendants(matching: .any)["user-profile-screen"]
        XCTAssertTrue(profileScreen.waitForExistence(timeout: 8))
        middleSwipeRight(in: app)
        XCTAssertTrue(
            app.navigationBars["测试吧"].waitForExistence(timeout: 5),
            "贴吧列表用户主页右划只能返回原贴吧"
        )

        middleSwipeRight(in: app)
        XCTAssertTrue(app.navigationBars["进吧"].waitForExistence(timeout: 5))
    }

    func testForumThreadUserProfileRightSwipeNeverSkipsThread() {
        let app = launchApp()
        openTestForumFromHome(app)
        openFirstThread(in: app)

        for iteration in 0..<8 {
            let userButton = app.buttons["thread-main-user-button"]
            XCTAssertTrue(userButton.waitForExistence(timeout: 8))
            userButton.tap()

            let profileScreen = app.descendants(matching: .any)["user-profile-screen"]
            XCTAssertTrue(profileScreen.waitForExistence(timeout: 8))
            middleSwipeRight(in: app)

            assertProfileSwipeReturnsToThread(profileScreen, in: app, iteration: iteration)
        }

        middleSwipeRight(in: app)
        let detailScrollView = app.scrollViews["thread-detail-scroll-view"]
        XCTAssertTrue(
            detailScrollView.waitForNonExistence(timeout: 5),
            "帖子详情右划后详情页应先消失"
        )
        XCTAssertTrue(
            app.navigationBars["测试吧"].waitForExistence(timeout: 5),
            "帖子详情右划后应保留当前贴吧导航层"
        )
        XCTAssertTrue(
            app.scrollViews["forum-threads-scroll-view"].waitForExistence(timeout: 5),
            "帖子详情右划后应显示当前贴吧的帖子列表"
        )
        XCTAssertFalse(app.textFields["输入吧名"].isHittable, "不得越级返回进吧根页")
        XCTAssertFalse(app.buttons["thread-favorite-button"].exists)
    }

    func testRightSwipeOnThreadImageDismissesWithoutOpeningPreview() {
        let app = launchApp(scenario: "imageGesture")
        openFirstThread(in: app)

        let inlineImage = visibleThreadInlineImage(in: app)
        XCTAssertNotNil(inlineImage)
        guard let inlineImage else { return }

        if #available(iOS 26.0, *) {
            inlineImage.swipeRight()
        } else {
            let imageFrame = inlineImage.frame
            let appFrame = app.frame
            let visibleY = min(max(imageFrame.midY, appFrame.minY + 140), appFrame.maxY - 120)
            let localY = min(max((visibleY - imageFrame.minY) / imageFrame.height, 0.1), 0.9)
            let start = inlineImage.coordinate(
                withNormalizedOffset: CGVector(dx: 0.4, dy: localY)
            )
            let end = app.coordinate(withNormalizedOffset: CGVector(
                dx: 0.9,
                dy: (visibleY - appFrame.minY) / appFrame.height
            ))
            start.press(forDuration: 0.05, thenDragTo: end)
        }

        let preview = app.descendants(matching: .any)["full-screen-image-pager"]
        XCTAssertFalse(preview.waitForExistence(timeout: 1), "图片区域右划不得打开全屏预览")
        if #available(iOS 26.0, *) {
            XCTAssertTrue(app.navigationBars["首页"].waitForExistence(timeout: 5))
        } else {
            XCTAssertTrue(app.buttons["更多"].waitForExistence(timeout: 3))
            middleSwipeRight(in: app)
            XCTAssertTrue(app.navigationBars["首页"].waitForExistence(timeout: 5))
        }
    }

    func testTappingThreadImageStillOpensPreview() {
        let app = launchApp(
            scenario: "imageGesture",
            account: "loggedIn",
            additionalArguments: ["UITEST_RESET_CONTENT_SUBMISSION"]
        )
        openFirstThread(in: app)

        for iteration in 0..<3 {
            let inlineImage = visibleThreadInlineImage(in: app)
            XCTAssertNotNil(inlineImage)
            guard let inlineImage else { return }
            inlineImage.tap()

            XCTAssertTrue(
                app.descendants(matching: .any)["full-screen-image-pager"].waitForExistence(timeout: 5),
                "第\(iteration + 1)次真正点按图片仍应打开全屏预览"
            )
            XCTAssertFalse(app.navigationBars["回复用户"].exists, "点击媒体不得触发回帖编辑器")
            dismissFullScreenImageBySingleTap(in: app)

            let sourceIsHittable = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "hittable == true"),
                object: inlineImage
            )
            XCTAssertEqual(
                XCTWaiter.wait(for: [sourceIsHittable], timeout: 5),
                .completed,
                "第\(iteration + 1)次关闭后应缩回同一张帖子图片"
            )
            XCTAssertTrue(app.buttons["thread-favorite-button"].exists)
        }
    }

    func testHomeImageStaysAlignedAfterPreviewDismissAndScrollReuse() {
        let app = launchApp(scenario: "imageGesture")
        let media = app.buttons["media-item-image-1001-1"]
        XCTAssertTrue(media.waitForExistence(timeout: 8))
        if media.isHittable == false {
            let feed = app.scrollViews.firstMatch
            XCTAssertTrue(feed.exists)
            feed.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78))
                .press(
                    forDuration: 0.05,
                    thenDragTo: feed.coordinate(
                        withNormalizedOffset: CGVector(dx: 0.5, dy: 0.58)
                    )
                )
        }
        let mediaIsHittable = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hittable == true"),
            object: media
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [mediaIsHittable], timeout: 5),
            .completed,
            "小屏或无障碍大字体下，短距离滚动后主页图片应完整可见"
        )

        let initialFrame = media.frame
        let initialImage = media.screenshot().image
        let initialAttachment = XCTAttachment(image: initialImage)
        initialAttachment.name = "home-image-before-preview"
        initialAttachment.lifetime = .deleteOnSuccess
        add(initialAttachment)
        print("HOME_IMAGE_REUSE initialFrame=\(initialFrame)")
        media.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["full-screen-image-pager"]
                .waitForExistence(timeout: 5)
        )
        dismissFullScreenImageBySingleTap(in: app)
        XCTAssertTrue(media.waitForExistence(timeout: 5))

        let feed = app.scrollViews["home-feed-scroll-view"]
        XCTAssertTrue(feed.exists)
        let upwardStart = feed.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
        let upwardEnd = feed.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.28))
        var upwardDragCount = 0
        while media.isHittable, upwardDragCount < 3 {
            upwardStart.press(
                forDuration: 0.05,
                thenDragTo: upwardEnd,
                withVelocity: 300,
                thenHoldForDuration: 0.1
            )
            upwardDragCount += 1
        }
        XCTAssertFalse(media.isHittable, "滚动后应先让图片离屏，以覆盖 LazyVStack 复用路径")

        let downwardStart = feed.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.28))
        let downwardEnd = feed.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
        for _ in 0..<upwardDragCount {
            downwardStart.press(
                forDuration: 0.05,
                thenDragTo: downwardEnd,
                withVelocity: 300,
                thenHoldForDuration: 0.1
            )
        }

        XCTAssertTrue(media.isHittable, "返回并滚动后应能再次看到同一张主页图片")
        let finalFrame = media.frame
        let finalImage = media.screenshot().image
        let finalAttachment = XCTAttachment(image: finalImage)
        finalAttachment.name = "home-image-after-scroll-reuse"
        finalAttachment.lifetime = .deleteOnSuccess
        add(finalAttachment)
        print("HOME_IMAGE_REUSE finalFrame=\(finalFrame)")
        XCTAssertGreaterThanOrEqual(
            finalFrame.minY,
            app.frame.minY,
            "像素比较前图片顶部必须完整回到可见区域"
        )
        XCTAssertTrue(app.frame.insetBy(dx: -1, dy: -1).contains(finalFrame))
        // The native tabs may be above the feed or on either vertical edge.
        // Never let the sampled pixels include a tab, wherever it is hosted.
        for name in ["首页", "进吧", "我的"] {
            let tab = rootTab(name, in: app)
            XCTAssertTrue(tab.exists)
            XCTAssertFalse(tab.frame.intersects(finalFrame), "图片被“\(name)”标签遮挡")
        }
        XCTAssertEqual(media.frame.width, initialFrame.width, accuracy: 1)
        XCTAssertEqual(media.frame.height, initialFrame.height, accuracy: 1)
        assertScreenshotsVisuallyMatch(
            initialImage,
            finalImage,
            context: "主页图片预览返回并滚动复用后"
        )
        media.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["full-screen-image-pager"]
                .waitForExistence(timeout: 5),
            "滚动复用后的图片仍应从当前位置打开"
        )
    }

    func testHomeImageStaysAlignedAcrossRapidDismissAndScrollCycles() {
        let app = launchApp(scenario: "imageGesture")
        let media = app.buttons["media-item-image-1001-1"]
        XCTAssertTrue(media.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForHittable(media, expected: true, timeout: 5))
        let baselineFrame = media.frame
        let baselineImage = media.screenshot().image
        let feed = app.scrollViews["home-feed-scroll-view"]
        XCTAssertTrue(feed.exists)

        let upwardStart = feed.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.66))
        let upwardEnd = feed.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.52))
        let downwardStart = feed.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.52))
        let downwardEnd = feed.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.66))

        for cycle in 1...8 {
            media.tap()
            let pager = app.descendants(matching: .any)["full-screen-image-pager"]
            XCTAssertTrue(pager.waitForExistence(timeout: 3), "第\(cycle)轮没有打开图片")
            let surface = app.images["full-screen-image-zoom-surface-0"]
            XCTAssertTrue(surface.waitForExistence(timeout: 2))
            surface.coordinate(
                withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)
            ).tap()

            // Deliberately submit the scroll immediately after the dismissal
            // gesture instead of waiting for a source-is-hittable expectation.
            upwardStart.press(forDuration: 0.01, thenDragTo: upwardEnd)
            downwardStart.press(forDuration: 0.01, thenDragTo: downwardEnd)

            // The physical drags deliberately overlap dismissal, but their
            // inertial scrolling is not guaranteed to cancel at the same
            // instant. Wait for the source cell itself to stop moving before
            // beginning the next open cycle; otherwise a tap can merely stop
            // UIScrollView deceleration and never reach the image button.
            XCTAssertNotNil(
                waitForStableFrame(of: media),
                "第\(cycle)轮滚动未在下一次点击前稳定"
            )
            XCTAssertTrue(media.isHittable, "第\(cycle)轮返回滚动后图片不可点击")
            XCTAssertEqual(media.frame.minX, baselineFrame.minX, accuracy: 1)
            XCTAssertEqual(media.frame.width, baselineFrame.width, accuracy: 1)
            XCTAssertEqual(media.frame.height, baselineFrame.height, accuracy: 1)
            assertScreenshotsVisuallyMatch(
                baselineImage,
                media.screenshot().image,
                context: "第\(cycle)轮图片返回后立即滚动"
            )
        }
    }

    func testHomeImageCanScrollInTheFirstPostDismissalFrameWithoutMovingTheThumbnailLayer() {
        let app = launchApp(
            scenario: "imageGesture",
            additionalArguments: [
                "UITEST_IMAGE_DISMISS_SCROLL_RACE",
                "UITEST_IMAGE_DISMISS_SCROLL_RACE_VISUAL_HOLD",
                "UITEST_FORCE_IMAGE_TRANSITIONS"
            ]
        )
        let media = app.buttons["media-item-image-1001-1"]
        XCTAssertTrue(media.waitForExistence(timeout: 8))
        let feed = app.scrollViews["home-feed-scroll-view"]
        XCTAssertTrue(feed.exists)
        // `hittable` is insufficient on an SE-sized viewport: UIKit can tap a
        // partially clipped thumbnail, while production correctly refuses to
        // fly a hero into geometry that is not wholly represented on screen.
        // Centre the fixture first so this test exercises the real hero path on
        // every simulator rather than accidentally validating the fade fallback.
        for _ in 0..<4 {
            let visibleFeedFrame = feed.frame.insetBy(dx: 2, dy: 4)
            let mediaFrame = media.frame
            let isFullyVisible = media.isHittable
                && visibleFeedFrame.contains(mediaFrame)
            if isFullyVisible { break }

            let movesContentUp = mediaFrame.midY > visibleFeedFrame.midY
            let startY: CGFloat = movesContentUp ? 0.78 : 0.24
            let endY: CGFloat = movesContentUp ? 0.38 : 0.68
            feed.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: startY))
                .press(
                    forDuration: 0.05,
                    thenDragTo: feed.coordinate(
                        withNormalizedOffset: CGVector(dx: 0.5, dy: endY)
                    )
                )
        }
        let sourceIsHittable = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hittable == true"),
            object: media
        )
        XCTAssertEqual(XCTWaiter.wait(for: [sourceIsHittable], timeout: 5), .completed)
        XCTAssertTrue(
            feed.frame.insetBy(dx: 2, dy: 4).contains(media.frame),
            "图片必须完整进入列表可视区后再验证 hero 转场"
        )
        let probe = app.descendants(matching: .any)["image-dismiss-scroll-race-probe"]
        for cycle in 1...6 {
            XCTAssertTrue(media.isHittable, "第\(cycle)轮图片没有恢复到可点击位置")
            media.tap()

            let pager = app.descendants(matching: .any)["full-screen-image-pager"]
            XCTAssertTrue(pager.waitForExistence(timeout: 5))
            let surface = app.images["full-screen-image-zoom-surface-0"]
            XCTAssertTrue(surface.waitForExistence(timeout: 3))
            surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()

            XCTAssertTrue(probe.waitForExistence(timeout: 5))
            let expectedResult = "cycle=\(cycle);completed=1"
            let completed = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value BEGINSWITH %@", expectedResult),
                object: probe
            )
            XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 5), .completed)

            let result = probe.value as? String ?? ""
            print("IMAGE_DISMISS_SCROLL_RACE \(result)")
            let firstObservedScroll = diagnosticMetric(
                "firstScrollMs",
                from: result
            ) ?? -1
            XCTAssertGreaterThanOrEqual(firstObservedScroll, 0)
            let firstScrollAfterFinish = diagnosticMetric(
                "firstScrollAfterFinishMs",
                from: result
            ) ?? -1
            XCTAssertGreaterThanOrEqual(
                firstScrollAfterFinish,
                0,
                "转场代理销毁前不允许底层列表滚动"
            )
            XCTAssertLessThanOrEqual(
                firstScrollAfterFinish,
                34,
                "代理清理并恢复正式缩略图后，应在两个显示帧内允许列表滚动"
            )
            XCTAssertGreaterThanOrEqual(
                diagnosticMetric("scrollDeltaMilli", from: result) ?? 0,
                96_000
            )
            XCTAssertEqual(
                diagnosticMetric("sourceBitmap", from: result),
                1,
                "列表正式缩略图必须始终保留自己的 bitmap"
            )
            XCTAssertEqual(
                diagnosticMetric("maxHeroProxyCount", from: result),
                1,
                "自定义转场同时最多只能存在一个临时图片代理"
            )
            XCTAssertGreaterThanOrEqual(
                diagnosticMetric("heroProxySamples", from: result) ?? 0,
                3
            )
            XCTAssertEqual(
                diagnosticMetric("sourceVisibleWhileProxy", from: result),
                0,
                "正式缩略图与临时代理不得同时显示"
            )
            XCTAssertEqual(
                diagnosticMetric("scrollBeforeProxyCleanup", from: result),
                0,
                "临时代理存在时底层列表不得改变 contentOffset"
            )
            XCTAssertEqual(
                diagnosticMetric("proxyCountAtFirstScroll", from: result),
                0,
                "第一帧真实滚动前临时代理必须已完全销毁"
            )
            XCTAssertEqual(
                diagnosticMetric("sourceVisibleAtFirstScroll", from: result),
                1,
                "第一帧真实滚动必须由已恢复的正式缩略图负责显示"
            )
            XCTAssertEqual(diagnosticMetric("visibleImageStable", from: result), 1)
            XCTAssertEqual(
                diagnosticMetric("sourceRestored", from: result),
                1,
                "图片转场结束后必须完整恢复真实缩略图的位图、层级、透明度和变换"
            )
        }
    }

    func testHomeOpensAnotherImageOnFirstTapAfterDismissal() {
        let app = launchApp(scenario: "imageGesture")
        let firstImage = app.buttons["media-item-image-1001-1"]
        let secondImage = app.buttons["media-item-image-1001-2"]
        XCTAssertTrue(firstImage.waitForExistence(timeout: 8))
        XCTAssertTrue(secondImage.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForHittable(firstImage, expected: true, timeout: 5))
        XCTAssertTrue(waitForHittable(secondImage, expected: true, timeout: 5))

        // Cache physical coordinates before a modal covers the feed. Calling
        // `element.tap()` during an over-full-screen dismissal makes XCUITest
        // resolve {-1, -1} and inject no touch; users tap window coordinates.
        let appFrame = app.frame
        let firstImageFrame = firstImage.frame
        let secondImageFrame = secondImage.frame
        XCTAssertTrue(appFrame.intersects(firstImageFrame))
        XCTAssertTrue(appFrame.intersects(secondImageFrame))
        // SwiftUI can expose every child Button with the media container's
        // union frame. The fixture shows three equal-width thumbnails; derive
        // the first tile centre only in that overlap case.
        let usesSharedAccessibilityFrame =
            abs(firstImageFrame.minX - secondImageFrame.minX) < 1
            && abs(firstImageFrame.width - secondImageFrame.width) < 1
        let firstImageMidX = usesSharedAccessibilityFrame
            ? firstImageFrame.minX + firstImageFrame.width / 6
            : firstImageFrame.midX
        let firstImageCoordinate = app.coordinate(
            withNormalizedOffset: CGVector(
                dx: (firstImageMidX - appFrame.minX) / appFrame.width,
                dy: (firstImageFrame.midY - appFrame.minY) / appFrame.height
            )
        )
        let secondImageCoordinate = app.coordinate(
                withNormalizedOffset: CGVector(
                    dx: (secondImageFrame.midX - appFrame.minX) / appFrame.width,
                    dy: (secondImageFrame.midY - appFrame.minY) / appFrame.height
                )
        )

        for cycle in 1...6 {
            firstImageCoordinate.tap()
            let pager = app.descendants(matching: .any)["full-screen-image-pager"]
            XCTAssertTrue(pager.waitForExistence(timeout: 3), "第\(cycle)轮第一张图未打开")
            XCTAssertTrue(
                app.staticTexts["image-page-indicator"].waitForExistence(timeout: 2)
                    && app.staticTexts["image-page-indicator"].label == "第1张，共4张",
                "第\(cycle)轮应打开第一张图"
            )
            dismissFullScreenImageBySingleTap(in: app, timeout: 2)
            XCTAssertTrue(
                pager.waitForNonExistence(timeout: 2),
                "第\(cycle)轮第一张图的 dismissal 未完成"
            )

            // UIKit intentionally suppresses new input while a modal
            // transition is active. Start at the semantic dismissal boundary,
            // then inject exactly one physical tap with no cooldown or retry.
            secondImageCoordinate.tap()
            XCTAssertTrue(
                pager.waitForExistence(timeout: 2),
                "第\(cycle)轮返回后首次点击第二张图被丢弃"
            )
            XCTAssertTrue(
                app.staticTexts["image-page-indicator"].waitForExistence(timeout: 2)
                    && app.staticTexts["image-page-indicator"].label == "第2张，共4张",
                "第\(cycle)轮应直接打开第二张图，而不是残留第一张会话"
            )
            dismissFullScreenImageBySingleTap(in: app, timeout: 2)
            XCTAssertTrue(
                pager.waitForNonExistence(timeout: 2),
                "第\(cycle)轮第二张图的 dismissal 未完成"
            )
        }
    }

    func testReplyControlsUseAvailableWidthAtLargerSystemSizes() throws {
        for size in ["XL", "AccessibilityXXXL"] {
            let app = launchApp(additionalArguments: [
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size
            ])
            openFirstThread(in: app)
            XCTAssertTrue(waitForElement(named: "全部回复", in: app, maxSwipes: 22))
            let bar = app.descendants(matching: .any)["thread-reply-control-bar"]
            let frame = try XCTUnwrap(waitForStableFrame(of: bar, consecutiveSamples: 3))
            let all = app.buttons["thread-reply-controls"]
            let sort = app.buttons["thread-reply-sort-0"]
            XCTAssertGreaterThanOrEqual(frame.height, 44)
            if app.frame.width <= 440 {
                XCTAssertEqual(frame.width, app.frame.width, accuracy: 2)
            }
            if size == "XL", app.frame.width >= 375 {
                XCTAssertEqual(all.frame.midY, sort.frame.midY, accuracy: 1)
                let onlyAuthor = app.buttons["只看楼主"]
                XCTAssertTrue(waitForHittable(onlyAuthor, expected: true, timeout: 3))
                onlyAuthor.tap()
                XCTAssertTrue(onlyAuthor.isSelected)
                all.tap()
                XCTAssertTrue(all.isSelected)
                sort.tap()
                XCTAssertTrue(sort.isSelected)
            }
            app.terminate()
        }
    }

    func testThreadDetailShowsReplyControls() {
        let app = launchApp()

        openFirstThread(in: app)

        XCTAssertTrue(waitForElement(named: "全部回复", in: app, maxSwipes: 30))
        XCTAssertTrue(app.descendants(matching: .any)["只看楼主"].exists)
        XCTAssertTrue(app.buttons["按热门排列回复"].exists)
        XCTAssertTrue(app.buttons["按正序排列回复"].exists)
        XCTAssertTrue(app.buttons["按倒序排列回复"].exists)

        XCTAssertTrue(app.buttons["更多"].exists)
        app.buttons["更多"].tap()
        XCTAssertTrue(app.buttons["复制链接"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["刷新"].exists)
        app.buttons["复制链接"].tap()
        XCTAssertTrue(app.alerts["已复制链接"].waitForExistence(timeout: 5))
        app.alerts["已复制链接"].buttons["好"].tap()

        XCTAssertTrue(app.buttons["搜索本吧"].exists)
        app.buttons["搜索本吧"].tap()
        XCTAssertTrue(app.textFields["search-input"].waitForExistence(timeout: 10))
    }

    func testThreadLevelBadgeStaysOnOneLine() {
        let app = launchApp()
        openFirstThread(in: app)

        let referenceHeight = visibleLevelBadge(authorID: 1, in: app).frame.height
        assertAuthorIdentityIsSingleRow(authorID: 1, isMainPost: true, includesThreadAuthorBadge: true, in: app)
        let badge = visibleLevelBadge(authorID: 2, in: app)
        XCTAssertEqual(badge.label, "贴吧等级13 血之磐涅")
        XCTAssertEqual(
            badge.frame.height,
            referenceHeight,
            accuracy: 1,
            "长等级徽章应与同字号短徽章保持相同的单行高度"
        )
        assertAuthorIdentityIsSingleRow(authorID: 2, isMainPost: false, in: app)
        attachScreenshot(named: "fixture-single-line-user-level-badge")
    }

    func testThreadLevelBadgeStaysOnOneLineAtAccessibilityXXXL() {
        let app = launchApp(additionalArguments: [
            "-UIPreferredContentSizeCategoryName",
            "UICTContentSizeCategoryAccessibilityXXXL"
        ])
        openFirstThread(in: app)

        let referenceHeight = visibleLevelBadge(authorID: 1, in: app).frame.height
        assertAuthorIdentityIsSingleRow(authorID: 1, isMainPost: true, includesThreadAuthorBadge: true, in: app)
        let badge = visibleLevelBadge(authorID: 2, in: app)
        XCTAssertEqual(badge.label, "贴吧等级13 血之磐涅")
        XCTAssertEqual(
            badge.frame.height,
            referenceHeight,
            accuracy: 1,
            "无障碍大字体下长等级徽章仍应保持单行高度"
        )
        assertAuthorIdentityIsSingleRow(authorID: 2, isMainPost: false, in: app)
        attachScreenshot(named: "fixture-single-line-user-level-badge-axxxl")
    }

    func testAboutShowsProjectAndBundledDependencyLicenses() {
        let app = launchApp()

        rootTab("我的", in: app).tap()
        XCTAssertTrue(waitForElement(named: "关于 TiebaPure", in: app, maxSwipes: 4))
        app.buttons["关于 TiebaPure"].tap()
        XCTAssertTrue(waitForLabelContaining("infinityf4p", in: app, maxSwipes: 2))
        XCTAssertTrue(waitForLabelContaining("开源与许可", in: app, maxSwipes: 4))
        XCTAssertTrue(waitForLabelContaining("GPL-3.0-only", in: app, maxSwipes: 5))
        XCTAssertTrue(waitForLabelContaining("SwiftProtobuf", in: app, maxSwipes: 5))
        XCTAssertTrue(waitForLabelContaining("Apache-2.0", in: app, maxSwipes: 5))

        let gplRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "GPL-3.0-only")
        ).firstMatch
        XCTAssertTrue(gplRow.waitForExistence(timeout: 3))
        gplRow.tap()
        XCTAssertTrue(waitForLabelContaining("GNU GENERAL PUBLIC LICENSE", in: app, maxSwipes: 2))

        app.navigationBars["TiebaPure-iOS"].buttons.firstMatch.tap()
        let dependencyRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "Apache-2.0")
        ).firstMatch
        XCTAssertTrue(dependencyRow.waitForExistence(timeout: 3))
        dependencyRow.tap()
        XCTAssertTrue(waitForLabelContaining("Apache License", in: app, maxSwipes: 2))
    }

    func testFixtureEmptyStateIsDeterministic() {
        let app = launchApp(scenario: "empty")
        XCTAssertTrue(app.staticTexts["暂无推荐"].waitForExistence(timeout: 8))
    }

    func testFixtureErrorStateOffersAccessibleRetry() {
        let app = launchApp(scenario: "error")
        XCTAssertTrue(waitForLabelContaining("网络不可用", in: app, maxSwipes: 1))
        XCTAssertTrue(app.buttons["重试"].exists)
    }

    func testPaginationFailureKeepsContentAndRetriesSamePage() {
        let app = launchApp(scenario: "paginationFailure")
        XCTAssertTrue(threadRows(in: app).firstMatch.waitForExistence(timeout: 8))
        let retry = app.buttons["重试"]
        if waitForElement(named: "重试", in: app, maxSwipes: 8) == false {
            XCTAssertTrue(waitForElement(named: "加载更多", in: app, maxSwipes: 8))
            app.buttons["加载更多"].tap()
            XCTAssertTrue(waitForElement(named: "重试", in: app, maxSwipes: 8))
        }
        retry.tap()
        XCTAssertFalse(retry.waitForExistence(timeout: 2))
        XCTAssertTrue(threadRows(in: app).firstMatch.exists)
    }

    func testTallInlineImageOffersOriginalEntry() {
        let app = launchApp(scenario: "longContent")
        openFirstThread(in: app)
        XCTAssertTrue(waitForLabelContaining("查看原图", in: app, maxSwipes: 20))
    }

    func testThreadDetailMainReplyAndSubpostsWrapWithoutTruncation() {
        let app = launchApp(scenario: "longContent")
        openFirstThread(in: app)

        let mainText = elementWithIdentifier(
            "thread-main-text",
            in: app,
            maxSwipes: 0
        )
        XCTAssertNotNil(mainText)
        XCTAssertGreaterThan(mainText?.frame.height ?? 0, 120)

        let replyText = elementWithIdentifier(
            "thread-reply-text",
            in: app,
            maxSwipes: 20
        )
        XCTAssertNotNil(replyText)
        XCTAssertGreaterThan(replyText?.frame.height ?? 0, 100)

        let previewText = elementWithIdentifier(
            "thread-subpost-preview-text",
            in: app,
            maxSwipes: 8
        )
        XCTAssertNotNil(previewText)
        XCTAssertGreaterThan(previewText?.frame.height ?? 0, 80)

        XCTAssertTrue(waitForElement(named: "查看全部4条回复", in: app, maxSwipes: 6))
        app.buttons["查看全部4条回复"].tap()
        XCTAssertTrue(app.navigationBars["2楼的回复(4条)"].waitForExistence(timeout: 8))

        let parentText = elementWithIdentifier(
            "thread-subpost-parent-text",
            in: app,
            maxSwipes: 0
        )
        XCTAssertNotNil(parentText)
        XCTAssertGreaterThan(parentText?.frame.height ?? 0, 100)

        let subpostText = elementWithIdentifier(
            "thread-subpost-text",
            in: app,
            maxSwipes: 8
        )
        XCTAssertNotNil(subpostText)
        XCTAssertGreaterThan(subpostText?.frame.height ?? 0, 80)
        XCTAssertTrue(app.descendants(matching: .any)["thread-subpost-metadata"].exists)
    }

    func testDraggingFromReplyAvatarScrollsWithoutOpeningProfile() throws {
        let app = launchApp(scenario: "unnumberedSubposts", account: "loggedIn", disableAnimations: false)
        openFirstThread(in: app)
        XCTAssertTrue(waitForElement(named: "查看全部35条回复", in: app, maxSwipes: 12))
        app.buttons["查看全部35条回复"].firstMatch.tap()
        let done = app.buttons["thread-subpost-done"]
        XCTAssertTrue(waitForHittable(done, expected: true, timeout: 8))

        // Start over a visible author, not the gap between rows. A plain
        // button can otherwise follow the finger and treat release as a tap.
        let first = app.buttons["thread-subpost-like-button-3999"]
        let before = try XCTUnwrap(waitForStableFrame(of: first, consecutiveSamples: 3))
        let bounds = app.frame
        let authors = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "thread-user-button-"))
        let frame = try XCTUnwrap(authors.allElementsBoundByAccessibilityElement.map(\.frame).first {
            $0.midY > bounds.midY && $0.maxY < bounds.maxY - 60 && $0.width > 34
        })
        let drag = app.coordinate(withNormalizedOffset: .zero).withOffset(
            CGVector(dx: frame.minX - bounds.minX + 17, dy: frame.midY - bounds.minY)
        )
        drag.press(
            forDuration: 0.1, thenDragTo: drag.withOffset(CGVector(dx: 0, dy: -200)),
            withVelocity: 410, thenHoldForDuration: 0.22
        )
        XCTAssertFalse(app.descendants(matching: .any)["user-profile-screen"].exists)
        let after = try XCTUnwrap(waitForStableFrame(of: first, consecutiveSamples: 3))
        XCTAssertLessThan(after.minY, before.minY - 100)
        XCTAssertTrue(done.isHittable)
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 6))
    }

    func testNestedRepliesWithoutFloorNumbersScrollPastFirst29ToLastChild() {
        let app = launchApp(scenario: "unnumberedSubposts", account: "loggedIn")
        openFirstThread(in: app)
        XCTAssertTrue(waitForElement(named: "查看全部35条回复", in: app, maxSwipes: 12))
        app.buttons["查看全部35条回复"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["2楼的回复(35条)"].waitForExistence(timeout: 8))
        // The fixture returns 29 + 6 unnumbered replies in descending ID order.
        XCTAssertTrue(app.buttons["thread-subpost-like-button-3999"].waitForExistence(timeout: 8))
        XCTAssertTrue(waitForElement(named: "thread-subpost-like-button-3965", in: app, maxSwipes: 18))
        XCTAssertFalse(app.buttons["subposts-load-more"].exists)
        attachScreenshot(named: "fixture-nested-replies-page-two")
    }

    func testShortPreviewCanOpenDetailsAndLikeReplies() {
        let app = launchApp(scenario: "success", account: "loggedIn")
        openFirstThread(in: app)
        XCTAssertTrue(waitForElement(named: "查看全部2条回复", in: app, maxSwipes: 12))
        app.buttons["查看全部2条回复"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["2楼的回复(2条)"].waitForExistence(timeout: 8))
        let button = app.buttons["thread-subpost-like-button-3001"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
        XCTAssertTrue(waitForLikeState(button, label: "取消点赞", count: 2))
    }

    func testSubpostPreviewSeparatesRepliesWithoutExpandingOpenAllButton() {
        let app = launchApp(scenario: "subpostReference")
        openFirstThread(in: app)

        XCTAssertTrue(waitForElement(named: "查看全部4条回复", in: app, maxSwipes: 20))
        let previewRows = app.descendants(matching: .any)
            .matching(identifier: "thread-subpost-preview-text")
            .allElementsBoundByIndex
        XCTAssertGreaterThanOrEqual(previewRows.count, 3)

        for index in 1..<3 {
            let verticalGap = previewRows[index].frame.minY - previewRows[index - 1].frame.maxY
            XCTAssertEqual(verticalGap, 8, accuracy: 1)
        }

        XCTAssertEqual(app.buttons["查看全部4条回复"].frame.height, 36, accuracy: 1)
    }

    func testSubpostPreviewAuthorAndReplyTargetOpenIndependentProfiles() {
        let app = launchApp(scenario: "subpostReference")
        openFirstThread(in: app)

        XCTAssertTrue(waitForElement(named: "查看全部4条回复", in: app, maxSwipes: 20))
        let authorLink = app.links["合成内容作者"].firstMatch
        XCTAssertTrue(authorLink.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForHittable(authorLink, expected: true, timeout: 5))

        let replyTargetLink = app.links["被回复用户"]
        XCTAssertTrue(
            replyTargetLink.waitForExistence(timeout: 5),
            "被回复用户名应保留用户链接语义"
        )
        XCTAssertTrue(waitForHittable(replyTargetLink, expected: true, timeout: 5))
        attachScreenshot(named: "fixture-subpost-preview-two-native-links")

        authorLink.tap()
        XCTAssertTrue(app.descendants(matching: .any)["user-profile-screen"].waitForExistence(timeout: 8))
        assertProfileName("合成内容作者", in: app)
        app.navigationBars["用户主页"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["更多"].waitForExistence(timeout: 5))

        let restoredReplyTargetLink = app.links["被回复用户"]
        XCTAssertTrue(restoredReplyTargetLink.waitForExistence(timeout: 5))
        restoredReplyTargetLink.tap()
        XCTAssertTrue(app.descendants(matching: .any)["user-profile-screen"].waitForExistence(timeout: 8))
        assertProfileName("被回复用户", in: app)
    }

    func testSubpostPreviewLayoutRemainsStableAfterProfileRoundTrip() {
        let app = launchApp(scenario: "subpostReference")
        openFirstThread(in: app)

        XCTAssertTrue(waitForElement(named: "查看全部4条回复", in: app, maxSwipes: 20))
        let initialRows = app.descendants(matching: .any)
            .matching(identifier: "thread-subpost-preview-text")
            .allElementsBoundByIndex
        XCTAssertGreaterThanOrEqual(initialRows.count, 3)
        let initialFrames = initialRows.prefix(3).map(\.frame)
        attachScreenshot(named: "fixture-subpost-preview-before-profile")

        let authorLink = app.links["合成内容作者"].firstMatch
        XCTAssertTrue(authorLink.waitForExistence(timeout: 5))
        authorLink.tap()
        XCTAssertTrue(app.descendants(matching: .any)["user-profile-screen"].waitForExistence(timeout: 8))
        middleSwipeRight(in: app)
        XCTAssertTrue(app.buttons["更多"].waitForExistence(timeout: 8))

        let restoredRows = app.descendants(matching: .any)
            .matching(identifier: "thread-subpost-preview-text")
            .allElementsBoundByIndex
        XCTAssertGreaterThanOrEqual(restoredRows.count, 3)
        let restoredFrames = restoredRows.prefix(3).map(\.frame)
        attachScreenshot(named: "fixture-subpost-preview-after-profile")

        for index in 0..<3 {
            XCTAssertEqual(restoredFrames[index].height, initialFrames[index].height, accuracy: 1)
            if index > 0 {
                let initialGap = initialFrames[index].minY - initialFrames[index - 1].maxY
                let restoredGap = restoredFrames[index].minY - restoredFrames[index - 1].maxY
                XCTAssertEqual(restoredGap, initialGap, accuracy: 1)
                XCTAssertEqual(restoredGap, 8, accuracy: 1)
            }
        }
    }

    func testSubpostPreviewLayoutRemainsStableAfterNativeBackRoundTrip() {
        let app = launchApp(scenario: "subpostReference")
        openFirstThread(in: app)

        XCTAssertTrue(waitForElement(named: "查看全部4条回复", in: app, maxSwipes: 20))
        let initialRows = app.descendants(matching: .any)
            .matching(identifier: "thread-subpost-preview-text")
            .allElementsBoundByIndex
        XCTAssertGreaterThanOrEqual(initialRows.count, 3)
        let initialFrames = initialRows.prefix(3).map(\.frame)

        let authorLink = app.links["合成内容作者"].firstMatch
        XCTAssertTrue(authorLink.waitForExistence(timeout: 5))
        authorLink.tap()
        XCTAssertTrue(app.descendants(matching: .any)["user-profile-screen"].waitForExistence(timeout: 8))
        app.navigationBars["用户主页"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["更多"].waitForExistence(timeout: 8))

        let restoredRows = app.descendants(matching: .any)
            .matching(identifier: "thread-subpost-preview-text")
            .allElementsBoundByIndex
        XCTAssertGreaterThanOrEqual(restoredRows.count, 3)
        let restoredFrames = restoredRows.prefix(3).map(\.frame)

        for index in 0..<3 {
            XCTAssertEqual(restoredFrames[index].height, initialFrames[index].height, accuracy: 1)
            if index > 0 {
                let initialGap = initialFrames[index].minY - initialFrames[index - 1].maxY
                let restoredGap = restoredFrames[index].minY - restoredFrames[index - 1].maxY
                XCTAssertEqual(restoredGap, initialGap, accuracy: 1)
                XCTAssertEqual(restoredGap, 8, accuracy: 1)
            }
        }
    }

    func testExpandedSubpostUsesSecondaryInteractiveUserNames() {
        let app = launchApp(scenario: "subpostReference")
        openFirstThread(in: app)

        XCTAssertTrue(waitForElement(named: "查看全部4条回复", in: app, maxSwipes: 20))
        app.buttons["查看全部4条回复"].tap()
        XCTAssertTrue(app.navigationBars["2楼的回复(4条)"].waitForExistence(timeout: 8))

        let authorButton = app.buttons
            .matching(identifier: "thread-user-button-1")
            .firstMatch
        XCTAssertTrue(authorButton.waitForExistence(timeout: 5))
        XCTAssertEqual(authorButton.value as? String, "灰色用户名")

        let replyText = app.descendants(matching: .any)
            .matching(identifier: "thread-subpost-text")
            .firstMatch
        XCTAssertTrue(replyText.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForHittable(replyText, expected: true, timeout: 5))
        XCTAssertTrue(
            replyText.label.contains("被回复用户") ||
                (replyText.value as? String)?.contains("被回复用户") == true
        )
        attachScreenshot(named: "fixture-expanded-subpost-secondary-usernames")

        authorButton.tap()
        XCTAssertTrue(app.descendants(matching: .any)["user-profile-screen"].waitForExistence(timeout: 8))
        assertProfileName("合成内容作者", in: app)
        app.navigationBars["用户主页"].buttons.element(boundBy: 0).tap()

        XCTAssertTrue(app.navigationBars["2楼的回复(4条)"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.links["被回复用户"].waitForExistence(timeout: 5))
        let replyTargetLinks = app.links
            .matching(identifier: "被回复用户")
            .allElementsBoundByIndex
        let restoredReplyTargetLink = replyTargetLinks.first(where: \.isHittable)
        XCTAssertNotNil(
            restoredReplyTargetLink,
            "完整楼中楼中应有一个位于当前 sheet、可点击的被回复用户名链接"
        )
        guard let restoredReplyTargetLink else { return }
        restoredReplyTargetLink.tap()
        XCTAssertTrue(app.descendants(matching: .any)["user-profile-screen"].waitForExistence(timeout: 8))
        assertProfileName("被回复用户", in: app)
    }

    func testExpandedSubpostUsesLabelFreeSectionDivider() {
        let app = launchApp(scenario: "subpostReference")
        openFirstThread(in: app)

        XCTAssertTrue(waitForElement(named: "查看全部4条回复", in: app, maxSwipes: 20))
        app.buttons["查看全部4条回复"].tap()
        XCTAssertTrue(app.navigationBars["2楼的回复(4条)"].waitForExistence(timeout: 8))

        let parentMetadata = app.descendants(matching: .any)["thread-subpost-parent-metadata"]
        let firstReply = app.descendants(matching: .any)
            .matching(identifier: "thread-subpost-text")
            .firstMatch

        XCTAssertTrue(parentMetadata.waitForExistence(timeout: 5))
        XCTAssertTrue(firstReply.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["层主内容"].exists)
        XCTAssertFalse(app.staticTexts["楼中楼回复"].exists)

        XCTAssertLessThan(parentMetadata.frame.maxY, firstReply.frame.minY)
        XCTAssertGreaterThanOrEqual(
            firstReply.frame.minY - parentMetadata.frame.maxY,
            12
        )
        attachScreenshot(named: "fixture-expanded-subpost-label-free-divider")
    }

    func testSubpostUserProfileRightSwipeReturnsOnlyToSubpostSheet() {
        let app = launchApp(scenario: "subpostReference")
        openFirstThread(in: app)

        XCTAssertTrue(waitForElement(named: "查看全部4条回复", in: app, maxSwipes: 20))
        app.buttons["查看全部4条回复"].tap()
        let subpostNavigationBar = app.navigationBars["2楼的回复(4条)"]
        XCTAssertTrue(subpostNavigationBar.waitForExistence(timeout: 8))

        let authorButton = app.buttons
            .matching(identifier: "thread-user-button-1")
            .firstMatch
        XCTAssertTrue(authorButton.waitForExistence(timeout: 5))
        authorButton.tap()

        let profileScreen = app.descendants(matching: .any)["user-profile-screen"]
        XCTAssertTrue(profileScreen.waitForExistence(timeout: 8))
        middleSwipeRight(in: app)

        let profileDismissed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: profileScreen
        )
        XCTAssertEqual(XCTWaiter.wait(for: [profileDismissed], timeout: 5), .completed)
        XCTAssertTrue(
            subpostNavigationBar.waitForExistence(timeout: 5),
            "楼中楼用户主页右划只能返回楼中楼，不能同时关闭楼中楼"
        )

        subpostDismissSwipeRight(in: app)
        XCTAssertFalse(subpostNavigationBar.waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["更多"].waitForExistence(timeout: 5))
    }

    func testThreadDetailTextSupportsNativeCopySelection() {
        let app = launchApp(
            scenario: "longContent",
            account: "loggedIn",
            additionalArguments: ["UITEST_RESET_CONTENT_SUBMISSION"]
        )
        openFirstThread(in: app)

        let mainText = app.descendants(matching: .any)["thread-main-text"]
        XCTAssertTrue(mainText.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForHittable(mainText, expected: true, timeout: 5))
        mainText.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.2))
            .press(forDuration: 1.2)

        let copyControl = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label IN %@", ["复制", "拷贝", "Copy"]))
            .firstMatch
        XCTAssertTrue(copyControl.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForHittable(copyControl, expected: true, timeout: 5))
        copyControl.tap()
        XCTAssertFalse(app.navigationBars["回复用户"].exists, "长按复制不得触发回帖编辑器")
        XCTAssertTrue(app.buttons["更多"].exists)
    }

    func testIssue54IPadSubpostTextSelectionStaysResponsive() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("仅在 iPad 设备矩阵中运行。")
        }
        let app = launchApp(scenario: "longContent", disableAnimations: false)
        XCUIDevice.shared.orientation = .landscapeLeft
        addTeardownBlock {
            XCUIDevice.shared.orientation = .portrait
        }
        openFirstThread(in: app)

        let previewText = app.descendants(matching: .any)
            .matching(identifier: "thread-subpost-preview-text")
            .firstMatch
        let detailScrollView = app.scrollViews["thread-detail-scroll-view"]
        XCTAssertTrue(detailScrollView.waitForExistence(timeout: 8))
        for _ in 0..<20 {
            if previewText.exists { break }
            detailScrollView.swipeUp()
        }
        // A sliver of the text can be hittable while the long-press point
        // is below the iPad window. Put the actual selection point in view.
        XCTAssertTrue(scrollToHittable(previewText, in: detailScrollView, requireVisibleCenter: true))

        for iteration in 0..<5 {
            previewText.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.5))
                .press(forDuration: 1.2)

            let copyControl = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label IN %@", ["复制", "拷贝", "Copy"]))
                .firstMatch
            XCTAssertTrue(
                copyControl.waitForExistence(timeout: 5),
                "第\(iteration + 1)次楼中楼文本选择后界面失去响应"
            )
            XCTAssertTrue(waitForHittable(copyControl, expected: true, timeout: 5))
            copyControl.tap()
            XCTAssertTrue(
                app.buttons["更多"].waitForExistence(timeout: 5),
                "第\(iteration + 1)次复制后帖子页失去响应"
            )
        }

        let openAllButton = app.buttons["查看全部4条回复"]
        for _ in 0..<8 where openAllButton.exists == false || openAllButton.isHittable == false {
            detailScrollView.swipeUp()
        }
        XCTAssertTrue(openAllButton.exists && openAllButton.isHittable)
        openAllButton.tap()
        XCTAssertTrue(
            app.navigationBars["2楼的回复(4条)"].waitForExistence(timeout: 8),
            "反复选择楼中楼文字后仍应可以打开回复列表"
        )
    }

    func testIssue60IPadTitleAndMainPostSelectionStayResponsive() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("仅在 iPad 设备矩阵中运行。")
        }
        let app = launchApp(scenario: "longContent", disableAnimations: false)
        openFirstThread(in: app)

        let targets = [
            app.descendants(matching: .any)["thread-main-title"],
            app.descendants(matching: .any)["thread-main-text"]
        ]
        for target in targets {
            XCTAssertTrue(target.waitForExistence(timeout: 8))
            XCTAssertTrue(waitForHittable(target, expected: true, timeout: 5))
            for iteration in 0..<3 {
                target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
                    .press(forDuration: 1.2)
                let copyControl = app.descendants(matching: .any)
                    .matching(NSPredicate(format: "label IN %@", ["复制", "拷贝", "Copy"]))
                    .firstMatch
                XCTAssertTrue(
                    copyControl.waitForExistence(timeout: 5),
                    "第\(iteration + 1)次长按标题或主楼后界面失去响应"
                )
                XCTAssertTrue(waitForHittable(copyControl, expected: true, timeout: 5))
                copyControl.tap()
                XCTAssertTrue(
                    app.buttons["更多"].waitForExistence(timeout: 5),
                    "复制后帖子工具栏应继续响应"
                )
            }
        }
    }

    func testIssue62ThreadSearchRepeatedlyOpensWithoutFreezing() {
        let app = launchApp(disableAnimations: false)
        openFirstThread(in: app)

        for iteration in 0..<5 {
            let search = app.buttons["搜索本吧"]
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            XCTAssertTrue(waitForHittable(search, expected: true, timeout: 5))
            search.tap()

            let searchBar = app.navigationBars["测试吧搜索"]
            XCTAssertTrue(
                searchBar.waitForExistence(timeout: 8),
                "第\(iteration + 1)次从帖子打开搜索时界面失去响应"
            )
            XCTAssertTrue(app.textFields["search-input"].exists)
            if UIDevice.current.userInterfaceIdiom == .pad {
                let input = app.textFields["search-input"]
                input.tap()
                input.typeText("1")
                XCTAssertTrue(
                    (input.value as? String)?.contains("1") == true,
                    "第\(iteration + 1)次打开搜索后输入框应继续响应"
                )
                rootTab("首页", in: app).tap()
                XCTAssertTrue(threadRows(in: app).firstMatch.waitForExistence(timeout: 8))
                if iteration < 4 { openFirstThread(in: app) }
                continue
            }
            let back = searchBar.buttons.firstMatch
            XCTAssertTrue(waitForHittable(back, expected: true, timeout: 5))
            back.tap()
            XCTAssertTrue(
                app.buttons["更多"].waitForExistence(timeout: 8),
                "第\(iteration + 1)次退出帖子搜索后来源页失去响应"
            )
        }
    }

    func testIssue63HomeAvatarProfileThreadNavigationStaysResponsive() {
        let app = launchApp(disableAnimations: false)
        let user = app.buttons["feed-user-button-1"].firstMatch
        XCTAssertTrue(user.waitForExistence(timeout: 45))
        XCTAssertTrue(waitForHittable(user, expected: true, timeout: 5))
        user.tap()

        let profile = app.descendants(matching: .any)["user-profile-screen"]
        XCTAssertTrue(profile.waitForExistence(timeout: 8), "从首页头像进入主页时不应卡死")
        let profileThread = app.buttons["user-profile-thread-row-1002"]
        XCTAssertTrue(profileThread.waitForExistence(timeout: 8))
        XCTAssertTrue(scrollToHittable(profileThread, in: app.scrollViews["user-profile-screen"]))
        profileThread.tap()
        XCTAssertTrue(
            app.buttons["更多"].waitForExistence(timeout: 8),
            "从首页主页进入用户帖子时不应卡死"
        )
    }

    func testIssue37RepeatedProfileNavigationAndTextSelectionStayResponsive() {
        let app = launchApp(
            scenario: "longContent",
            account: "loggedIn",
            additionalArguments: ["UITEST_RESET_CONTENT_SUBMISSION"],
            disableAnimations: false
        )
        openFirstThread(in: app)

        for iteration in 0..<3 {
            let author = app.buttons["thread-main-user-button"]
            XCTAssertTrue(author.waitForExistence(timeout: 8))
            XCTAssertTrue(waitForHittable(author, expected: true, timeout: 5))
            author.tap()

            let profile = app.descendants(matching: .any)["user-profile-screen"]
            XCTAssertTrue(
                profile.waitForExistence(timeout: 8),
                "第\(iteration + 1)次打开用户主页时界面失去响应"
            )

            let back = app.navigationBars["用户主页"].buttons.element(boundBy: 0)
            XCTAssertTrue(waitForHittable(back, expected: true, timeout: 5))
            back.tap()
            XCTAssertTrue(
                app.descendants(matching: .any)["thread-favorite-button"]
                    .waitForExistence(timeout: 8),
                "第\(iteration + 1)次返回帖子时越过了来源页或界面失去响应"
            )
        }

        let mainText = app.descendants(matching: .any)["thread-main-text"]
        XCTAssertTrue(mainText.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForHittable(mainText, expected: true, timeout: 5))
        mainText.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.2))
            .press(forDuration: 1.2)

        let copyControl = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label IN %@", ["复制", "拷贝", "Copy"]))
            .firstMatch
        XCTAssertTrue(copyControl.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForHittable(copyControl, expected: true, timeout: 5))
    }

    func testLongSubpostSheetScrollsWithoutDismissingAwayFromTop() throws {
        let app = launchApp(scenario: "longContent", disableAnimations: false)
        openFirstThread(in: app)
        XCTAssertTrue(waitForElement(named: "查看全部4条回复", in: app, maxSwipes: 24))
        app.buttons["查看全部4条回复"].tap()
        let title = app.navigationBars["2楼的回复(4条)"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        let parent = app.descendants(matching: .any)["thread-subpost-parent-metadata"]
        let startY = try XCTUnwrap(waitForStableFrame(of: parent)).minY
        let drag = app.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.68))
        drag.press(
            forDuration: 0.05, thenDragTo: drag.withOffset(CGVector(dx: 0, dy: -290)),
            withVelocity: 320, thenHoldForDuration: 0.3
        )
        let middle = try XCTUnwrap(waitForStableFrame(of: parent, consecutiveSamples: 3)).minY
        XCTAssertLessThan(middle, startY - 160)
        // This exceeds the dismissal distance, but starts inside the list.
        let returnDrag = app.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.42))
        returnDrag.press(
            forDuration: 0.05, thenDragTo: returnDrag.withOffset(CGVector(dx: 0, dy: 140)),
            withVelocity: 270, thenHoldForDuration: 0.3
        )
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        let returned = try XCTUnwrap(waitForStableFrame(of: parent, consecutiveSamples: 3)).minY
        XCTAssertGreaterThan(returned, middle + 80)
        XCTAssertLessThan(returned, startY - 30)

        // The moving content can be offscreen while its transparent system
        // sheet still intercepts every tap. Reopen from the same parent.
        let open = app.buttons["查看全部4条回复"]
        let done = app.buttons["thread-subpost-done"]
        func closeSheet() {
            XCTAssertTrue(waitForHittable(done, expected: true, timeout: 6))
            done.tap()
            XCTAssertTrue(title.waitForNonExistence(timeout: 6))
            XCTAssertTrue(waitForHittable(open, expected: true, timeout: 6))
        }
        closeSheet()
        open.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 6))
        closeSheet()
    }

    func testShortSubpostSheetReturnsToRestAfterAlternatingDrags() throws {
        let app = launchApp(disableAnimations: false)
        openFirstThread(in: app)
        XCTAssertTrue(waitForElement(named: "查看全部2条回复", in: app, maxSwipes: 12))
        app.buttons["查看全部2条回复"].firstMatch.tap()
        let title = app.navigationBars["2楼的回复(2条)"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        let parent = app.descendants(matching: .any)["thread-subpost-parent-metadata"]
        let startFrame = try XCTUnwrap(waitForStableFrame(of: parent))
        let titleY = title.frame.minY
        // Compare a fixed region of the screen. A screenshot of the element
        // itself would follow a misplaced row and hide a new gap at the top.
        func parentRegion() throws -> UIImage {
            let image = XCUIScreen.main.screenshot().image
            let pixels = try XCTUnwrap(image.cgImage)
            let scale = CGFloat(pixels.width) / image.size.width
            let bounds = CGRect(x: 0, y: title.frame.maxY, width: image.size.width,
                                height: startFrame.maxY - title.frame.maxY + 10)
            let region = bounds.applying(CGAffineTransform(scaleX: scale, y: scale)).integral
            return UIImage(cgImage: try XCTUnwrap(pixels.cropping(to: region)))
        }
        let initial = try parentRegion()
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.41))
        for dy in [54.0, -64.0, 60.0, -68.0] {
            start.press(
                forDuration: 0.05,
                thenDragTo: start.withOffset(CGVector(dx: 0, dy: dy)),
                withVelocity: 110,
                thenHoldForDuration: 0.2
            )
            XCTAssertTrue(title.exists)
            let settledY = try XCTUnwrap(waitForStableFrame(of: parent, consecutiveSamples: 3)).minY
            XCTAssertEqual(title.frame.minY, titleY, accuracy: 2)
            assertScreenshotsVisuallyMatch(initial, try parentRegion(), context: "楼中楼收回后不能留下空白")
            XCTAssertEqual(settledY, startFrame.minY, accuracy: 2)
        }
        attachScreenshot(named: "short-subpost-resting-position")
        start.press(
            forDuration: 0.05,
            thenDragTo: start.withOffset(CGVector(dx: 0, dy: 240)),
            withVelocity: 320,
            thenHoldForDuration: 0.2
        )
        XCTAssertTrue(title.waitForNonExistence(timeout: 5))
    }

    func testSubpostRightSwipeDismissesTheWholeSheet() {
        let app = launchApp(
            scenario: "subpostReference",
            disableAnimations: false
        )
        openFirstThread(in: app)

        XCTAssertTrue(waitForElement(named: "查看全部4条回复", in: app, maxSwipes: 20))
        let openAllButton = app.buttons["查看全部4条回复"]
        XCTAssertEqual(openAllButton.frame.height, 36, accuracy: 1)
        let sourceFrameBeforePresentation = openAllButton.frame
        openAllButton.tap()
        let navigationBar = app.navigationBars["2楼的回复(4条)"]
        XCTAssertTrue(navigationBar.waitForExistence(timeout: 8))
        XCTAssertTrue(
            app.buttons["更多"].waitForExistence(timeout: 3),
            "楼中楼呈现不能重建帖子页或破坏其导航状态"
        )
        let sheetSurface = app.descendants(matching: .any)["subpost-sheet-surface"]
        XCTAssertTrue(sheetSurface.waitForExistence(timeout: 5))
        XCTAssertEqual(
            sheetSurface.frame.maxY,
            app.frame.maxY,
            accuracy: 1,
            "楼中楼可移动表面必须覆盖底部安全区，不能露出灰色底层页面"
        )
        attachScreenshot(named: "fixture-subpost-reference-layout")

        let restingFrame = navigationBar.frame
        let shortPullStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.32))
        let shortPullEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.39))
        shortPullStart.press(
            forDuration: 0.05,
            thenDragTo: shortPullEnd,
            withVelocity: 40,
            thenHoldForDuration: 0.25
        )
        XCTAssertTrue(navigationBar.waitForExistence(timeout: 3))
        XCTAssertEqual(navigationBar.frame.minY, restingFrame.minY, accuracy: 2)

        let parentMetadata = app.descendants(matching: .any)["thread-subpost-parent-metadata"]
        XCTAssertTrue(parentMetadata.waitForExistence(timeout: 5))
        let partialSwipeStart = parentMetadata.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)
        )
        let partialSwipeEnd = partialSwipeStart.withOffset(CGVector(dx: 56, dy: 0))
        partialSwipeStart.press(
            forDuration: 0.05,
            thenDragTo: partialSwipeEnd,
            withVelocity: 80,
            thenHoldForDuration: 0.25
        )
        XCTAssertTrue(navigationBar.waitForExistence(timeout: 3))
        XCTAssertEqual(navigationBar.frame.minY, restingFrame.minY, accuracy: 2)
        XCTAssertEqual(navigationBar.frame.minX, restingFrame.minX, accuracy: 2)

        let pullStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.30))
        let pullEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
        pullStart.press(
            forDuration: 0.05,
            thenDragTo: pullEnd,
            withVelocity: 300,
            thenHoldForDuration: 0.3
        )
        let pullDismissed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: navigationBar
        )
        XCTAssertEqual(XCTWaiter.wait(for: [pullDismissed], timeout: 5), .completed)
        XCTAssertTrue(waitForElement(named: "查看全部4条回复", in: app, maxSwipes: 2))
        XCTAssertEqual(
            app.buttons["查看全部4条回复"].frame.minY,
            sourceFrameBeforePresentation.minY,
            accuracy: 3,
            "下拉关闭后帖子阅读位置不能跳回主楼"
        )

        for cycle in 0..<3 {
            XCTAssertTrue(
                waitForElement(named: "查看全部4条回复", in: app, maxSwipes: 2)
            )
            app.buttons["查看全部4条回复"].tap()
            XCTAssertTrue(navigationBar.waitForExistence(timeout: 8))

            XCTAssertEqual(
                app.navigationBars.matching(identifier: "2楼的回复(4条)").count,
                1,
                "任一时刻只能存在一层楼中楼"
            )
            let swipeStart = app.coordinate(
                withNormalizedOffset: CGVector(dx: 0.35, dy: 0.45)
            )
            let swipeEnd = app.coordinate(
                withNormalizedOffset: CGVector(dx: 0.88, dy: 0.45)
            )
            swipeStart.press(
                forDuration: 0.05,
                thenDragTo: swipeEnd,
                withVelocity: 300,
                thenHoldForDuration: 0.4
            )

            let dismissed = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"),
                object: navigationBar
            )
            XCTAssertEqual(
                XCTWaiter.wait(for: [dismissed], timeout: 5),
                .completed,
                "第 \(cycle + 1) 轮楼中楼应只关闭一次"
            )
            XCTAssertTrue(app.buttons["更多"].waitForExistence(timeout: 3))
        }

        attachScreenshot(named: "fixture-subpost-returned-to-thread")
    }

    func testOriginalOnOpenLoadsOnlyAfterOpeningGalleryAndFollowsPaging() {
        let app = launchApp(
            scenario: "imageGesture",
            additionalArguments: ["UITEST_READING_MEDIA_ORIGINAL_ON_OPEN"]
        )
        let source = app.buttons["media-item-image-1001-1"]
        XCTAssertTrue(waitForHittable(source, expected: true, timeout: 8))
        source.tap()
        let original = app.buttons["view-original-image"]
        let indicator = app.staticTexts["image-page-indicator"]
        // Cross the three-controller residency window and return to both
        // evicted pages. Their original-image state must become usable again.
        let path = [0, 1, 2, 3, 2, 1, 0]
        for (step, index) in path.enumerated() {
            let page = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label == %@", "第\(index + 1)张，共4张"), object: indicator
            )
            XCTAssertEqual(XCTWaiter.wait(for: [page], timeout: 6), .completed)
            let loaded = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label == %@", "原图已加载"), object: original
            )
            XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 8), .completed)
            let surface = app.images["full-screen-image-zoom-surface-\(index)"]
            XCTAssertTrue(surface.waitForExistence(timeout: 5))
            XCTAssertEqual(surface.frame.midX, app.frame.midX, accuracy: 1)
            if step + 1 < path.count {
                if path[step + 1] > index {
                    surface.swipeLeft()
                } else {
                    surface.swipeRight()
                }
            }
        }
        attachScreenshot(named: "automatic-original")
        dismissFullScreenImageBySingleTap(in: app)
        XCTAssertTrue(waitForHittable(source, expected: true, timeout: 5))
    }

    func testFullScreenImageOffersDownloadAndTapReturnsToSource() {
        let app = launchApp(additionalArguments: [
            "UITEST_IMAGE_VIEWER",
            "UITEST_ZOOM_DIAGNOSTICS",
            "UITEST_IMAGE_PROGRESS_DELAY"
        ])

        let originalButton = app.buttons["view-original-image"]
        let saveButton = app.buttons["save-current-image"]
        XCTAssertTrue(originalButton.waitForExistence(timeout: 8))
        XCTAssertTrue(saveButton.waitForExistence(timeout: 8))
        let metadataLoaded = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@", "3.5MB"),
            object: originalButton
        )
        XCTAssertEqual(XCTWaiter.wait(for: [metadataLoaded], timeout: 5), .completed)
        XCTAssertTrue(originalButton.label.contains("查看原图"))
        XCTAssertEqual(saveButton.label, "下载图片")
        XCTAssertFalse(app.buttons["关闭图片"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["full-screen-image-pager"].exists)

        let zoomSurface = app.images["full-screen-image-zoom-surface-0"]
        XCTAssertTrue(zoomSurface.waitForExistence(timeout: 5))
        XCTAssertEqual(zoomSurface.value as? String, "缩放 100%")
        let zoomDiagnostics = app.descendants(matching: .any)[
            "full-screen-image-zoom-diagnostics-0"
        ]
        XCTAssertTrue(zoomDiagnostics.waitForExistence(timeout: 3))

        let exercisesUserGestureZoom = app.frame.width < 700
        if exercisesUserGestureZoom {
            zoomSurface.pinch(withScale: 1.5, velocity: 1)
            let zoomed = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value != %@", "缩放 100%"),
                object: zoomSurface
            )
            XCTAssertEqual(XCTWaiter.wait(for: [zoomed], timeout: 5), .completed)
            XCTAssertTrue(
                app.descendants(matching: .any)["full-screen-image-pager"].exists,
                "捏合缩放不应关闭图片页"
            )
            XCTAssertFalse(app.buttons["关闭图片"].exists)

            let enlargedPercentage = Int(
                (zoomSurface.value as? String ?? "").filter(\.isNumber)
            ) ?? 100
            XCTAssertGreaterThan(enlargedPercentage, 100)
        }
        let zoomDiagnosticValue = zoomDiagnostics.value as? String ?? ""
        XCTAssertTrue(
            zoomDiagnosticValue.contains("layer=UIImageView"),
            "全屏缩放必须直接作用在 UIKit 图片层"
        )
        if exercisesUserGestureZoom {
            let firstCallback = diagnosticMetric(
                "first",
                from: zoomDiagnosticValue
            )
            XCTAssertNotNil(firstCallback)
            XCTAssertGreaterThanOrEqual(firstCallback ?? -1, 0)
            XCTAssertGreaterThan(
                diagnosticMetric("callbacks", from: zoomDiagnosticValue) ?? 0,
                0,
                "真实捏合必须持续驱动原生图片层：\(zoomDiagnosticValue)"
            )
        }

        // XCUITest intentionally emits a synthetic pinch at roughly 6–8 Hz,
        // so its 130 ms gap measures event generation rather than app latency.
        // Drive the same production zoom path at display cadence and assert
        // that each image-layer update stays within a frame budget instead.
        let renderProbe = app.descendants(matching: .any)[
            "full-screen-image-render-probe-result-0"
        ]
        XCTAssertTrue(renderProbe.waitForExistence(timeout: 3))
        let renderProbeCompleted = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", "completed=true"),
            object: renderProbe
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [renderProbeCompleted], timeout: 5),
            .completed,
            "缩放渲染探针未完成：result=\(renderProbe.value ?? "nil")"
        )
        let renderProbeValue = renderProbe.value as? String ?? ""
        print("ZOOM_RENDER_PROBE \(renderProbeValue)")
        let maximumFramesPerSecond = diagnosticMetric(
            "maxFPS",
            from: renderProbeValue
        ) ?? 60
        let minimumExpectedFrames = Int(
            (Double(maximumFramesPerSecond) * 0.8 * 0.7).rounded(.down)
        )
        XCTAssertGreaterThanOrEqual(
            diagnosticMetric("frames", from: renderProbeValue) ?? 0,
            minimumExpectedFrames,
            "缩放渲染探针应达到设备刷新率相关门槛：\(renderProbeValue)"
        )
        let twoFrameBudgetMilliseconds = Int(ceil(
            2_000 / Double(max(maximumFramesPerSecond, 1))
        ))
        XCTAssertLessThanOrEqual(
            diagnosticMetric("p95FrameGap", from: renderProbeValue) ?? .max,
            twoFrameBudgetMilliseconds,
            "至少 95% 的缩放帧应在两帧预算内：\(renderProbeValue)"
        )
        // maxFrameGap and maxWork are deliberately printed but not asserted on.
        // Each is a max over ~49 frames, so one shared-runner scheduling hiccup
        // decides it. The p95 above is the stable gate that still catches jank.

        if exercisesUserGestureZoom {
            // The real pinch above has already enlarged the image. A single
            // double tap must therefore reset it. XCUITest cannot reliably
            // synthesize either gesture into a page-hosted scroll view on
            // iPad, where the display-cadence render probe above covers the
            // same production zoom layer instead.
            zoomSurface.coordinate(
                withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)
            ).doubleTap()
            let reset = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value == %@", "缩放 100%"),
                object: zoomSurface
            )
            XCTAssertEqual(
                XCTWaiter.wait(for: [reset], timeout: 5),
                .completed,
                "双击缩小未完成：surface=\(zoomSurface.value ?? "nil"), diagnostics=\(zoomDiagnostics.value ?? "nil")"
            )
            XCTAssertGreaterThanOrEqual(
                diagnosticMetric(
                    "doubleTaps",
                    from: zoomDiagnostics.value as? String ?? ""
                ) ?? 0,
                1,
                "双击必须由原生缩放控制器处理：\(zoomDiagnostics.value ?? "nil")"
            )
        }

        XCTAssertTrue(originalButton.label.contains("查看原图"))
        XCTAssertTrue(originalButton.label.contains("3.5MB"))
        originalButton.tap()
        let loadingState = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@", "原图下载进度"),
            object: originalButton
        )
        XCTAssertEqual(XCTWaiter.wait(for: [loadingState], timeout: 2), .completed)
        XCTAssertTrue(
            originalButton.label.contains("%"),
            "下载进度应直接包含在 VoiceOver 可读的按钮标签中"
        )
        attachScreenshot(named: "fixture-image-viewer-original-progress")
        let originalLoaded = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "原图已加载"),
            object: originalButton
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [originalLoaded], timeout: 5),
            .completed,
            "点击查看原图后应切换到原图已加载状态"
        )

        saveButton.tap()
        XCTAssertTrue(app.alerts["图片已保存"].waitForExistence(timeout: 5))
        app.alerts["图片已保存"].buttons["好"].tap()

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.3)).tap()

        XCTAssertTrue(app.staticTexts["图片来源页"].waitForExistence(timeout: 5))

        let sourceImage = app.descendants(matching: .any)["image-viewer-source-image"]
        XCTAssertTrue(sourceImage.waitForExistence(timeout: 3))
        let sourceIsHittable = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hittable == true"),
            object: sourceImage
        )
        XCTAssertEqual(XCTWaiter.wait(for: [sourceIsHittable], timeout: 3), .completed)
        sourceImage.tap()
        let reopened = app.descendants(matching: .any)["full-screen-image-pager"]
            .waitForExistence(timeout: 5)
        XCTAssertTrue(reopened, "缩回来源位置后应能再次从同一图片放大")
        dismissFullScreenImageBySingleTap(in: app)
        let sourceIsHittableAgain = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hittable == true"),
            object: sourceImage
        )
        XCTAssertEqual(XCTWaiter.wait(for: [sourceIsHittableAgain], timeout: 5), .completed)
    }

    func testFirstFullScreenImageUpgradesLowResolutionPreviewWithoutPagingAway() {
        let app = launchApp(additionalArguments: [
            "UITEST_IMAGE_VIEWER",
            "UITEST_IMAGE_VIEWER_LOW_RESOLUTION_PREVIEW"
        ])

        let originalButton = app.buttons["view-original-image"]
        XCTAssertTrue(originalButton.waitForExistence(timeout: 8))
        let loaded = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "原图已加载"),
            object: originalButton
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [loaded], timeout: 8),
            .completed,
            "第一张低清预览应在当前页直接升级，不应要求先切换到其他图片"
        )
        XCTAssertFalse(
            app.staticTexts["image-page-indicator"].exists,
            "单图查看器不应显示分页指示器"
        )
    }

    func testFullScreenImageControlsFitAtAccessibilityXXXL() {
        assertFullScreenImageControlsFit(
            contentSizeCategory: "UICTContentSizeCategoryAccessibilityXXXL",
            screenshotName: "fixture-image-viewer-controls-axxxl"
        )
    }

    func testFullScreenImageControlsFitAtXXXL() {
        assertFullScreenImageControlsFit(
            contentSizeCategory: "UICTContentSizeCategoryXXXL",
            screenshotName: "fixture-image-viewer-controls-xxxl"
        )
    }

    private func assertFullScreenImageControlsFit(
        contentSizeCategory: String,
        screenshotName: String
    ) {
        let app = launchApp(additionalArguments: [
            "UITEST_IMAGE_VIEWER",
            "-UIPreferredContentSizeCategoryName",
            contentSizeCategory
        ])
        let originalButton = app.buttons["view-original-image"]
        let downloadButton = app.buttons["save-current-image"]
        XCTAssertTrue(originalButton.waitForExistence(timeout: 8))
        XCTAssertTrue(downloadButton.waitForExistence(timeout: 8))
        XCTAssertTrue(originalButton.isHittable)
        XCTAssertTrue(downloadButton.isHittable)

        let originalFrame = originalButton.frame
        let downloadFrame = downloadButton.frame
        assertMinimumTapTarget(originalButton)
        assertMinimumTapTarget(downloadButton)
        XCTAssertTrue(app.frame.insetBy(dx: 8, dy: 0).contains(originalFrame))
        XCTAssertTrue(app.frame.insetBy(dx: 8, dy: 0).contains(downloadFrame))
        XCTAssertFalse(originalFrame.intersects(downloadFrame))

        originalButton.tap()
        let loaded = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "原图已加载"),
            object: originalButton
        )
        XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 5), .completed)
        XCTAssertEqual(originalButton.frame.minX, originalFrame.minX, accuracy: 1)
        XCTAssertEqual(originalButton.frame.width, originalFrame.width, accuracy: 1)
        XCTAssertEqual(downloadButton.frame.minX, downloadFrame.minX, accuracy: 1)
        XCTAssertEqual(downloadButton.frame.width, downloadFrame.width, accuracy: 1)
        attachScreenshot(named: screenshotName)
    }

    func testFullScreenImageDoubleTapZoomUsesGestureRecognizer() {
        let app = launchApp(additionalArguments: ["UITEST_IMAGE_VIEWER"])
        let zoomSurface = app.images["full-screen-image-zoom-surface-0"]
        XCTAssertTrue(zoomSurface.waitForExistence(timeout: 8))
        XCTAssertEqual(zoomSurface.value as? String, "缩放 100%")

        zoomSurface.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)
        ).doubleTap()
        let zoomed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value != %@", "缩放 100%"),
            object: zoomSurface
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [zoomed], timeout: 5),
            .completed,
            "双击必须经过真实手势识别链放大图片"
        )

        zoomSurface.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)
        ).doubleTap()
        let reset = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "缩放 100%"),
            object: zoomSurface
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [reset], timeout: 5),
            .completed,
            "第二次双击必须经过真实手势识别链复位"
        )
    }

    func testFullScreenImageRightSwipeAndVerticalDragReturnToSource() {
        let app = launchApp(additionalArguments: ["UITEST_IMAGE_VIEWER"])
        let pager = app.descendants(matching: .any)["full-screen-image-pager"]
        let zoomSurface = app.images["full-screen-image-zoom-surface-0"]
        XCTAssertTrue(pager.waitForExistence(timeout: 8))
        XCTAssertTrue(zoomSurface.waitForExistence(timeout: 5))

        let shortStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.38, dy: 0.42))
        let shortEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.50))
        shortStart.press(forDuration: 0.2, thenDragTo: shortEnd)
        XCTAssertTrue(pager.waitForExistence(timeout: 2), "未达到阈值的斜向拖动应回弹")

        // Keep the physical x/y travel equal across device sizes. This used to
        // fall into the axis-lock dead zone and leave the image stationary.
        let downStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.20, dy: 0.35))
        let downEnd = downStart.withOffset(CGVector(dx: 240, dy: 240))
        downStart.press(forDuration: 0.1, thenDragTo: downEnd)
        XCTAssertTrue(app.staticTexts["图片来源页"].waitForExistence(timeout: 5))

        let sourceImage = app.descendants(matching: .any)["image-viewer-source-image"]
        XCTAssertTrue(sourceImage.waitForExistence(timeout: 3))
        XCTAssertTrue(waitForHittable(sourceImage, expected: true, timeout: 5))
        sourceImage.tap()
        XCTAssertTrue(pager.waitForExistence(timeout: 5))

        // Start above the bottom controls on compact screens so the image pan,
        // rather than the original-image button, owns the gesture.
        let upStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.30))
        let upEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.04))
        upStart.press(forDuration: 0.1, thenDragTo: upEnd)
        XCTAssertTrue(app.staticTexts["图片来源页"].waitForExistence(timeout: 5))

        XCTAssertTrue(waitForHittable(sourceImage, expected: true, timeout: 5))
        sourceImage.tap()
        XCTAssertTrue(pager.waitForExistence(timeout: 5))
        let rightStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.45))
        let rightEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.45))
        rightStart.press(forDuration: 0.1, thenDragTo: rightEnd)
        XCTAssertTrue(app.staticTexts["图片来源页"].waitForExistence(timeout: 5))
        XCTAssertFalse(pager.exists)
    }

    func testFullScreenImagePagingDoesNotConflictWithDismissGesture() {
        var app = launchApp(additionalArguments: [
            "UITEST_IMAGE_VIEWER",
            "UITEST_IMAGE_VIEWER_MULTIPLE"
        ])
        let indicator = app.staticTexts["image-page-indicator"]
        let firstSurface = app.images["full-screen-image-zoom-surface-0"]
        XCTAssertTrue(indicator.waitForExistence(timeout: 8))
        XCTAssertEqual(indicator.label, "第1张，共2张")
        XCTAssertTrue(firstSurface.waitForExistence(timeout: 5))

        firstSurface.swipeLeft()
        let secondPage = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "第2张，共2张"),
            object: indicator
        )
        XCTAssertEqual(XCTWaiter.wait(for: [secondPage], timeout: 5), .completed)
        XCTAssertTrue(app.images["full-screen-image-zoom-surface-1"].waitForExistence(timeout: 3))

        app.images["full-screen-image-zoom-surface-1"].swipeRight()
        let firstPage = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "第1张，共2张"),
            object: indicator
        )
        XCTAssertEqual(XCTWaiter.wait(for: [firstPage], timeout: 5), .completed)

        let rightStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.45))
        let rightEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.45))
        rightStart.press(forDuration: 0.1, thenDragTo: rightEnd)
        XCTAssertTrue(
            app.staticTexts["图片来源页"].waitForExistence(timeout: 5),
            "多图第一页右划应退出，而不是被分页手势吞掉"
        )

        app.terminate()
        app = launchApp(additionalArguments: [
            "UITEST_IMAGE_VIEWER",
            "UITEST_IMAGE_VIEWER_MULTIPLE"
        ])
        let reopened = app.staticTexts["image-page-indicator"]
        guard reopened.waitForExistence(timeout: 8) else {
            attachScreenshot(named: "fixture-gallery-relaunch-incomplete")
            return XCTFail("重新启动后第一次点击缩略图没有打开图库")
        }
        XCTAssertEqual(reopened.label, "第1张，共2张")
        XCTAssertTrue(app.images["full-screen-image-zoom-surface-0"].waitForExistence(timeout: 5))
        let verticalStart = app.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)
        )
        let verticalEnd = app.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78)
        )
        verticalStart.press(forDuration: 0.1, thenDragTo: verticalEnd)
        XCTAssertTrue(
            app.staticTexts["图片来源页"].waitForExistence(timeout: 5),
            "多图模式也应允许上下拖动退出"
        )
    }

    func testRemoteImageReplacesBitmapWhenReusableViewChangesURL() {
        let app = launchApp(additionalArguments: ["UITEST_REMOTE_IMAGE_REUSE"])
        let surface = app.descendants(matching: .any)["remote-image-reuse-surface"]
        let state = app.staticTexts["remote-image-reuse-state"]
        XCTAssertTrue(surface.waitForExistence(timeout: 5))
        XCTAssertTrue(state.waitForExistence(timeout: 5))

        let loadedA = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "已加载 A"),
            object: state
        )
        XCTAssertEqual(XCTWaiter.wait(for: [loadedA], timeout: 5), .completed)
        let imageA = surface.screenshot().image.pngData()

        app.buttons["remote-image-reuse-switch"].tap()
        let loadedB = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "已加载 B"),
            object: state
        )
        XCTAssertEqual(XCTWaiter.wait(for: [loadedB], timeout: 5), .completed)
        let imageB = surface.screenshot().image.pngData()

        XCTAssertNotEqual(
            imageA,
            imageB,
            "同一个列表图片视图换成新 URL 后必须替换位图，不能继续显示旧图片"
        )
    }

    func testManualRemoteImageAuthorizationDoesNotLeakAcrossReusedURL() {
        let app = launchApp(additionalArguments: [
            "UITEST_REMOTE_IMAGE_REUSE",
            "UITEST_REMOTE_IMAGE_REUSE_MANUAL"
        ])
        let state = app.staticTexts["remote-image-reuse-state"]
        let load = app.buttons["remote-image-reuse-load"]
        XCTAssertTrue(state.waitForExistence(timeout: 5))
        XCTAssertEqual(state.label, "等待加载 A")

        load.tap()
        let loadedA = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "已加载 A"),
            object: state
        )
        XCTAssertEqual(XCTWaiter.wait(for: [loadedA], timeout: 5), .completed)

        app.buttons["remote-image-reuse-switch"].tap()
        XCTAssertEqual(state.label, "等待加载 B")
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertEqual(
            state.label,
            "等待加载 B",
            "加载 A 的手动授权不得在同一复用视图换成 B 后继续生效"
        )

        load.tap()
        let loadedB = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "已加载 B"),
            object: state
        )
        XCTAssertEqual(XCTWaiter.wait(for: [loadedB], timeout: 5), .completed)
    }

    func testDataSavingImageFailureAllowsExplicitOriginalFallback() {
        let app = launchApp(additionalArguments: [
            "UITEST_READER_MEDIA_POLICY",
            "UITEST_READING_MEDIA_DATA_SAVING"
        ])
        let image = app.descendants(matching: .any)["thread-inline-image"]
        XCTAssertTrue(image.waitForExistence(timeout: 5))
        let failedPreview = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "图片预览加载失败，加载原图"),
            object: image
        )
        XCTAssertEqual(XCTWaiter.wait(for: [failedPreview], timeout: 5), .completed)

        image.tap()
        let loadedOriginal = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label BEGINSWITH %@", "查看"),
            object: image
        )
        XCTAssertEqual(XCTWaiter.wait(for: [loadedOriginal], timeout: 5), .completed)
        image.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["full-screen-image-pager"]
                .waitForExistence(timeout: 8)
        )
        XCTAssertFalse(app.buttons["关闭图片"].exists)
    }

    func testManualVideoCoverFailureStillAllowsPlayback() {
        let app = launchApp(additionalArguments: [
            "UITEST_READER_MEDIA_POLICY",
            "UITEST_READING_MEDIA_MANUAL"
        ])
        let video = app.buttons["加载视频封面"]
        XCTAssertTrue(video.waitForExistence(timeout: 5))
        video.tap()

        let failedCover = app.buttons["播放视频，封面加载失败"]
        XCTAssertTrue(failedCover.waitForExistence(timeout: 5))
        failedCover.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["full-screen-video-player"]
                .waitForExistence(timeout: 5)
        )
    }

    func testAutomaticVideoCoverFailureDoesNotBlockMediaDestinations() {
        let app = launchApp(additionalArguments: ["UITEST_READER_MEDIA_POLICY"])

        let video = app.buttons["播放视频，封面加载失败"]
        XCTAssertTrue(video.waitForExistence(timeout: 5))
        for cycle in 1...2 {
            video.tap()
            let player = app.descendants(matching: .any)["full-screen-video-player"]
            XCTAssertTrue(
                player.waitForExistence(timeout: 5),
                "无封面视频第\(cycle)次没有打开"
            )
            player.swipeDown(velocity: .slow)
            XCTAssertTrue(
                waitForHittable(video, expected: true, timeout: 5),
                "无封面视频第\(cycle)次退出后没有立即恢复交互"
            )
        }

        let gridVideo = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "测试视频，封面加载失败")
        ).firstMatch
        XCTAssertTrue(gridVideo.waitForExistence(timeout: 5))
        gridVideo.tap()
        XCTAssertTrue(
            app.staticTexts["reader-media-grid-action"]
                .waitForExistence(timeout: 5)
        )
        XCTAssertEqual(
            app.staticTexts["reader-media-grid-action"].label,
            "已打开媒体网格目标"
        )
    }

    private func startFixtureMovie(
        _ name: String,
        waitForForeground: Bool = false
    ) throws -> XCUIApplication {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "reader-" + name, withExtension: "mp4"))
        let app = launchApp(
            additionalArguments: ["UITEST_READER_MEDIA_POLICY", "UITEST_VIDEO_PREVIEW_HERO"]
                + (waitForForeground ? ["UITEST_VIDEO_WAIT_FOR_FOREGROUND"] : []),
            additionalEnvironment: ["TIEBAPURE_FIXTURE_MOVIE": try Data(contentsOf: url).base64EncodedString()],
            disableAnimations: false
        )
        let cover = app.buttons["播放视频"]
        guard waitForHittable(cover, expected: true, timeout: 10) else {
            XCTFail("视频封面没有加载")
            return app
        }
        cover.tap()
        let player = app.descendants(matching: .any)["full-screen-video-player"]
        XCTAssertTrue(player.waitForExistence(timeout: 8))
        if waitForForeground {
            XCTAssertTrue(app.buttons["video-unavailable-close"].waitForExistence(timeout: 5))
            returnFromBackground(app)
        }
        XCTAssertTrue(app.descendants(matching: .any)["video-loading-indicator"].waitForNonExistence(timeout: 8))
        XCTAssertFalse(app.descendants(matching: .any)["video-playback-failure"].exists)
        return app
    }

    private func playerButton(_ names: [String], in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label IN %@", names)).firstMatch
    }

    private func pausedMovieButton(in app: XCUIApplication) -> XCUIElement {
        if #available(iOS 17, *) {
            // On Duo the symbol remains visible when AVKit omits its label.
            // Check the player's state separately before accepting this button.
            return app.buttons.matching(NSPredicate(
                format: "label IN %@ OR (identifier == %@ AND label == '')",
                ["Play", "播放"], "Play/Pause"
            )).firstMatch
        }
        return playerButton(["Play", "播放"], in: app)
    }

    @available(iOS 17, *)
    private func movieState(_ expected: String, player: XCUIElement) -> Bool {
        let deadline = Date().addingTimeInterval(4)
        repeat {
            if let value = player.value as? String,
               value == expected || value.hasPrefix(expected + ":") {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.12))
        } while Date() < deadline
        return false
    }

    private func pausedMovieTime(in player: XCUIElement) -> Double? {
        guard let value = player.value as? String, value.hasPrefix("paused:") else { return nil }
        return Double(value.dropFirst("paused:".count))
    }

    private func pauseFixture(_ app: XCUIApplication) {
        let player = app.descendants(matching: .any)["full-screen-video-player"]
        if #available(iOS 17, *) {
            XCTAssertTrue(movieState("playing", player: player), "暂停前视频必须已在播放")
        }
        // AVKit hides its controls while XCTest resolves a label-based tap on
        // a busy simulator. Locate the actual Pause button in one snapshot,
        // then send a touch without resolving that transient button again.
        func pauseFrame(in node: XCUIElementSnapshot) -> CGRect? {
            let unlabeledToggle = node.identifier == "Play/Pause" && node.label.isEmpty
            if node.elementType == .button, !node.frame.isEmpty,
               ["Pause", "暂停"].contains(node.label) || unlabeledToggle {
                return node.frame
            }
            for child in node.children {
                if let frame = pauseFrame(in: child) { return frame }
            }
            return nil
        }
        func pauseControl(afterReveal: Bool = false) -> XCUICoordinate? {
            // The first snapshot after showing the controls can precede
            // AVKit's accessibility update. Wait for Pause before tapping
            // the video again, which would otherwise hide the controls.
            let deadline = Date().addingTimeInterval(afterReveal ? 2.5 : 0)
            repeat {
                if let root = try? app.snapshot(), let frame = pauseFrame(in: root) {
                    return app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
                        dx: frame.midX - root.frame.minX, dy: frame.midY - root.frame.minY
                    ))
                }
                if Date() >= deadline { break }
                RunLoop.current.run(until: Date().addingTimeInterval(0.12))
            } while Date() < deadline
            return nil
        }
        let play = pausedMovieButton(in: app)
        var paused = false
        for _ in 0..<2 {
            var control = pauseControl()
            if control == nil {
                player.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.32)).tap()
                control = pauseControl(afterReveal: true)
            }
            guard let control else { continue }
            control.tap()
            if play.waitForExistence(timeout: 3) {
                if #available(iOS 17, *) {
                    guard movieState("paused", player: player) else { continue }
                }
                paused = true
                break
            }
        }
        XCTAssertTrue(paused && play.isHittable, "未能通过系统播放控制暂停视频")
        XCTAssertFalse(app.buttons["video-unavailable-close"].exists)
    }

    func testBackgroundingDuringVideoPreparationCancelsAutoplay() throws {
        let app = try startFixtureMovie("wide", waitForForeground: true)
        let player = app.descendants(matching: .any)["full-screen-video-player"]
        let play = playerButton(["Play", "播放"], in: app)
        let pause = playerButton(["Pause", "暂停"], in: app)
        XCTAssertTrue(app.buttons["video-unavailable-close"].waitForNonExistence(timeout: 6))
        if !play.exists && !pause.exists {
            player.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.32)).tap()
        }
        XCTAssertFalse(pause.exists, "下载期间切到后台，返回后不应自动播放")
        guard waitForHittable(play, expected: true, timeout: 5) else {
            return XCTFail("下载完成后应由用户手动开始播放")
        }
        play.tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 4))
    }

    func testWideMovieControlsAndRotation() throws {
        let app = try startFixtureMovie("wide")
        pauseFixture(app)
        attachScreenshot(named: "fixture-video-wide")
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        let play = playerButton(["Play", "播放"], in: app)
        guard waitForHittable(play, expected: true, timeout: 5) else { return XCTFail("旋转后暂停状态丢失") }
        let player = app.descendants(matching: .any)["full-screen-video-player"]
        guard let rotated = waitForStableFrame(of: player, matching: { $0.width > $0.height }) else {
            attachScreenshot(named: "fixture-video-rotation-incomplete")
            return XCTFail("播放器没有完成横屏布局")
        }
        XCTAssertEqual(play.frame.midX, rotated.midX, accuracy: 4)
        attachScreenshot(named: "fixture-video-wide-landscape")
        let advance = playerButton(
            ["go forward 10 seconds", "Go Forward 10 Seconds", "快进10秒", "快进 10 秒", "前进10秒"],
            in: app
        )
        guard advance.isHittable else { return XCTFail("未找到前进十秒") }
        if #available(iOS 17, *) {
            let before = try XCTUnwrap(pausedMovieTime(in: player))
            advance.tap()
            let deadline = Date().addingTimeInterval(4)
            var after = pausedMovieTime(in: player)
            while Date() < deadline, (after ?? 0) < before + 9 {
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
                after = pausedMovieTime(in: player)
            }
            XCTAssertEqual(try XCTUnwrap(after) - before, 10, accuracy: 1)
        } else {
            advance.tap()
        }
        XCTAssertTrue(play.isHittable)
        play.tap()
        let pause = playerButton(["Pause", "暂停"], in: app)
        XCTAssertTrue(pause.waitForExistence(timeout: 3))
        let close = playerButton(["Close", "关闭", "完成"], in: app)
        guard close.isHittable else { return XCTFail("未显示关闭按钮") }
        close.tap()
        XCTAssertTrue(player.waitForNonExistence(timeout: 5))
    }

    func testTallMovieControlsAndDismissal() throws {
        let app = try startFixtureMovie("tall")
        pauseFixture(app)
        attachScreenshot(named: "fixture-video-tall")
        let player = app.descendants(matching: .any)["full-screen-video-player"]
        let frame = player.frame
        let start = player.coordinate(withNormalizedOffset: CGVector(dx: 0.42, dy: 0.32))
        for offset in [CGVector(dx: 45, dy: 0), CGVector(dx: 0, dy: 90)] {
            start.press(
                forDuration: 0.15, thenDragTo: start.withOffset(offset),
                withVelocity: .slow, thenHoldForDuration: 0.2
            )
            guard let restored = waitForStableFrame(of: player) else { return XCTFail("短拖动后播放器没有复位") }
            XCTAssertEqual(restored.midX, frame.midX, accuracy: 1)
            XCTAssertEqual(restored.midY, frame.midY, accuracy: 1)
        }
        player.swipeDown(velocity: .slow)
        XCTAssertTrue(waitForHittable(app.buttons["播放视频"], expected: true, timeout: 5))
    }

    func testVideoFailureCanRetryAndCloseAtAccessibilityXXXL() {
        let app = launchApp(additionalArguments: [
            "UITEST_READER_MEDIA_POLICY", "UITEST_VIDEO_PREVIEW_HERO",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        ])
        let cover = app.buttons["播放视频"]
        guard waitForHittable(cover, expected: true, timeout: 8) else { return XCTFail("视频入口不可用") }
        cover.tap()
        let retry = app.buttons["重试播放视频"]
        let close = app.buttons["video-unavailable-close"]
        guard waitForHittable(retry, expected: true, timeout: 6) else { return XCTFail("缺少重试入口") }
        retry.tap()
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeRight
        let player = app.descendants(matching: .any)["full-screen-video-player"]
        guard let rotated = waitForStableFrame(of: player, matching: { $0.width > $0.height }) else {
            attachScreenshot(named: "fixture-video-retry-rotation-incomplete")
            return XCTFail("视频失败页没有完成横屏布局")
        }
        attachScreenshot(named: "fixture-video-retry-ax")
        for button in [retry, close] {
            XCTAssertTrue(waitForHittable(button, expected: true, timeout: 6))
            assertMinimumTapTarget(button)
            XCTAssertTrue(rotated.insetBy(dx: -1, dy: -1).contains(button.frame))
        }
        XCTAssertFalse(close.frame.intersects(retry.frame))
        close.tap()
        XCTAssertTrue(app.descendants(matching: .any)["full-screen-video-player"].waitForNonExistence(timeout: 8))
    }

    func testVideoPreviewReturnsToItsCoverAndCanReopenImmediately() {
        let app = launchApp(additionalArguments: [
            "UITEST_READER_MEDIA_POLICY",
            "UITEST_VIDEO_PREVIEW_HERO"
        ])
        let video = app.buttons["播放视频"]
        XCTAssertTrue(video.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForHittable(video, expected: true, timeout: 5))
        guard let initialFrame = waitForStableFrame(of: video) else {
            return XCTFail("视频封面初始布局没有稳定")
        }

        let cycles = UIDevice.current.userInterfaceIdiom == .pad ? 5 : 2
        for cycle in 1...cycles {
            video.tap()
            let player = app.descendants(matching: .any)["full-screen-video-player"]
            XCTAssertTrue(
                player.waitForExistence(timeout: 5),
                "第\(cycle)次没有打开全屏视频"
            )
            let failure = app.descendants(matching: .any)["video-playback-failure"]
            XCTAssertTrue(
                failure.waitForExistence(timeout: 5),
                "DEBUG 视频夹具没有进入可重试的失败态"
            )
            XCTAssertFalse(
                app.descendants(matching: .any)["video-loading-indicator"].exists,
                "视频失败后加载指示器仍在显示"
            )
            if cycle == 1 {
                attachScreenshot(named: "fixture-video-failure")
            }
            player.swipeDown(velocity: .slow)
            guard waitForHittable(video, expected: true, timeout: 5) else {
                attachScreenshot(named: "fixture-video-dismiss-incomplete-\(cycle)")
                return XCTFail("第\(cycle)次关闭后视频封面没有恢复交互")
            }
            guard let restoredFrame = waitForStableFrame(of: video) else {
                return XCTFail("第\(cycle)次关闭后视频封面布局没有稳定")
            }
            XCTAssertEqual(restoredFrame.minX, initialFrame.minX, accuracy: 1)
            XCTAssertEqual(restoredFrame.minY, initialFrame.minY, accuracy: 1)
            XCTAssertEqual(restoredFrame.width, initialFrame.width, accuracy: 1)
            XCTAssertEqual(restoredFrame.height, initialFrame.height, accuracy: 1)
        }
    }

    func testFullScreenImageTransitionHandlesCroppedThumbnailAndOriginalRatio() {
        let arguments = [
            "UITEST_IMAGE_VIEWER",
            "UITEST_IMAGE_VIEWER_CROPPED_THUMBNAIL"
        ]
        let app = launchApp(additionalArguments: arguments)

        XCTAssertTrue(app.descendants(matching: .any)["full-screen-image-pager"]
            .waitForExistence(timeout: 8))
        dismissFullScreenImageBySingleTap(in: app)

        let sourceImage = app.descendants(matching: .any)["image-viewer-source-image"]
        XCTAssertTrue(sourceImage.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForHittable(sourceImage, expected: true, timeout: 5))
        sourceImage.tap()
        XCTAssertTrue(app.descendants(matching: .any)["full-screen-image-pager"]
            .waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.3)).tap()
        XCTAssertTrue(sourceImage.waitForExistence(timeout: 5))
    }

    func testSyntheticScreenshotMatrix() {
        let app = launchApp(scenario: "layoutPreview")
        XCTAssertTrue(threadRows(in: app).firstMatch.waitForExistence(timeout: 8))
        attachScreenshot(named: "fixture-home")

        let searchField = openGlobalSearch(in: app)
        searchField.typeText("合成测试")
        searchField.typeText("\n")
        XCTAssertTrue(threadRows(in: app).firstMatch.waitForExistence(timeout: 8))
        let searchScroll = app.scrollViews["search-results-scroll-view"]
        let searchSegmentedControl = app.segmentedControls.firstMatch
        let allFilter = app.segmentedControls.buttons["全部"]
        let searchControlBar = app.descendants(matching: .any)["search-result-controls"]
        let searchSortButton = app.buttons["排序：最新"]
        XCTAssertTrue(searchScroll.waitForExistence(timeout: 5))
        XCTAssertTrue(searchSegmentedControl.waitForExistence(timeout: 5))
        XCTAssertTrue(allFilter.waitForExistence(timeout: 5))
        XCTAssertTrue(searchControlBar.waitForExistence(timeout: 5))
        XCTAssertTrue(searchSortButton.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForHittable(allFilter, expected: true, timeout: 5))
        XCTAssertEqual(searchControlBar.frame.height, 40, accuracy: 1)
        XCTAssertEqual(allFilter.frame.midY, searchControlBar.frame.midY, accuracy: 1)
        XCTAssertEqual(searchSortButton.frame.midY, searchControlBar.frame.midY, accuracy: 1)
        XCTAssertLessThan(searchSegmentedControl.frame.midX, searchControlBar.frame.midX)
        XCTAssertGreaterThan(searchSortButton.frame.midX, searchControlBar.frame.midX)
        let fixedSearchFieldY = searchField.frame.minY
        attachScreenshot(named: "issue43-search-compact")

        searchScroll.swipeUp()
        if allFilter.isHittable {
            searchScroll.swipeUp()
        }
        XCTAssertEqual(searchField.frame.minY, fixedSearchFieldY, accuracy: 1)
        XCTAssertTrue(searchField.isHittable)
        XCTAssertFalse(allFilter.isHittable)
        attachScreenshot(named: "issue43-search-field-fixed")

        searchScroll.swipeDown()
        searchScroll.swipeDown()

        let openArea = app.descendants(matching: .any)
            .matching(identifier: "thread-open-area")
            .firstMatch
        XCTAssertTrue(openArea.waitForExistence(timeout: 8))
        openArea.tap()
        XCTAssertTrue(app.buttons["更多"].waitForExistence(timeout: 8))
        XCTAssertTrue(waitForElement(named: "全部回复", in: app, maxSwipes: 30))
        let replyControlBar = app.descendants(matching: .any)["thread-reply-control-bar"]
        let allRepliesButton = app.buttons["thread-reply-controls"]
        let ascendingSortButton = app.buttons["thread-reply-sort-0"]
        XCTAssertTrue(replyControlBar.waitForExistence(timeout: 5))
        XCTAssertTrue(allRepliesButton.waitForExistence(timeout: 5))
        XCTAssertTrue(ascendingSortButton.waitForExistence(timeout: 5))
        XCTAssertEqual(replyControlBar.frame.height, 44, accuracy: 1)
        XCTAssertEqual(allRepliesButton.frame.midY, replyControlBar.frame.midY, accuracy: 1)
        XCTAssertEqual(ascendingSortButton.frame.midY, replyControlBar.frame.midY, accuracy: 1)
        attachScreenshot(named: "issue43-thread-controls-compact")

        XCTAssertTrue(waitForLabelContaining("这个楼层没有楼中楼回复", in: app, maxSwipes: 4))
        attachScreenshot(named: "issue43-thread-metadata-spacing")
    }

    func testReaderCardsAndReplyControlsInDarkMode() {
        let app = launchApp(
            scenario: "imageGesture",
            additionalArguments: ["-dev.infinityf4p.tiebapure.appearance", "dark"],
            resetAppearance: false
        )
        XCTAssertTrue(threadRows(in: app).firstMatch.waitForExistence(timeout: 12))
        attachScreenshot(named: "dark-home-cards")
        openFirstThread(in: app)
        let sort = app.buttons["thread-reply-sort-2"]
        XCTAssertTrue(revealBySwipingUp(sort, in: app, maxSwipes: 12))
        attachScreenshot(named: "dark-reply-controls")
        XCTAssertTrue(app.buttons["只看楼主"].isHittable)
    }

    func testImageRotationKeepsScrolledHomeSourceVisible() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom != .phone)
        XCUIDevice.shared.orientation = .portrait
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        let app = launchApp(scenario: "imageGesture")
        let media = app.buttons["media-item-image-1004-1"]
        XCTAssertTrue(revealBySwipingUp(media, in: app, maxSwipes: 8))
        XCTAssertFalse(app.buttons["media-item-image-1001-1"].isHittable)
        media.tap()
        let pager = app.descendants(matching: .any)["full-screen-image-pager"]
        XCTAssertTrue(pager.waitForExistence(timeout: 8))
        XCUIDevice.shared.orientation = .landscapeLeft
        guard waitForStableFrame(of: pager, matching: { $0.width > $0.height }) != nil else {
            attachScreenshot(named: "fixture-gallery-rotation-incomplete")
            return XCTFail("图片预览没有完成横屏布局")
        }
        attachScreenshot(named: "landscape-gallery")
        dismissFullScreenImageBySingleTap(in: app)
        attachScreenshot(named: "landscape-home-after-image")
        XCTAssertTrue(waitForHittable(media, expected: true, timeout: 5))
        XCTAssertFalse(app.buttons["media-item-image-1001-1"].isHittable)
    }

    func testLandscapeHomeAndSearchLayout() {
        let app = launchApp()
        XCUIDevice.shared.orientation = .landscapeLeft
        addTeardownBlock {
            XCUIDevice.shared.orientation = .portrait
        }

        XCTAssertTrue(threadRows(in: app).firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForHittable(rootTab("首页", in: app), expected: true, timeout: 5))
        guard waitForStableFrame(of: app, matching: { $0.width > $0.height }) != nil else {
            attachScreenshot(named: "fixture-home-rotation-incomplete")
            return XCTFail("首页没有完成横屏布局")
        }
        attachScreenshot(named: "fixture-landscape-home")

        let searchField = openGlobalSearch(in: app)
        searchField.typeText("横屏")
        searchField.typeText("\n")
        XCTAssertTrue(threadRows(in: app).firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["排序：最新"].exists || waitForLabelContaining("最新", in: app, maxSwipes: 1))
        attachScreenshot(named: "fixture-landscape-search")
    }

    func testFixtureMediaCountMatrixIsAccessible() {
        let app = launchApp()
        XCTAssertTrue(threadRows(in: app).firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForLabelContaining("共4项媒体", in: app, maxSwipes: 2))
        XCTAssertTrue(waitForLabelContaining("共1项媒体", in: app, maxSwipes: 6))
        XCTAssertTrue(waitForLabelContaining("共3项媒体", in: app, maxSwipes: 6))
        attachScreenshot(named: "fixture-media-count-matrix")
    }

    func testForegroundBackgroundKeepsFixtureContent() throws {
        let app = launchApp(scenario: "refreshUpdate", disableAnimations: false)
        let first = app.buttons["确定性主帖：回复筛选与媒体布局"]
        let last = app.buttons["三张媒体网格布局"]
        let changed = app.buttons["下拉刷新已更新"]
        let scroll = app.scrollViews["home-feed-scroll-view"]
        XCTAssertTrue(first.waitForExistence(timeout: 25))
        #if targetEnvironment(simulator)
        if usesDuoDriver { try duo(app, .wide, "foreground-wide") }
        #endif
        for _ in 0..<3 where !last.isHittable { scroll.swipeUp() }
        XCTAssertTrue(last.isHittable)
        let before = try XCTUnwrap(waitForStableFrame(of: last, consecutiveSamples: 3))
        #if targetEnvironment(simulator)
        if usesDuoDriver { try duo(app, .stay, "foreground-scrolled") }
        #endif

        // A second page-one request inserts a distinct title in this fixture.
        // Repeated activation must leave both data and the visible row alone.
        func verifyReturn(to frame: CGRect, capture: String? = nil) throws {
            returnFromBackground(app)
            XCTAssertFalse(changed.waitForExistence(timeout: 2))
            XCTAssertFalse(app.descendants(matching: .any)["home-refresh-animation"].exists)
            // runningForeground may precede the end of the app switch animation.
            let canTap = waitForHittable(last, expected: true, timeout: 8)
            #if targetEnvironment(simulator)
            if usesDuoDriver, let capture { try duo(app, .stay, capture) }
            #endif
            XCTAssertTrue(canTap, "返回后原来的帖子不可点击")
            let after = try XCTUnwrap(waitForStableFrame(of: last, consecutiveSamples: 3))
            XCTAssertEqual(after.minY, frame.minY, accuracy: 2)
        }

        for cycle in 1...2 {
            try verifyReturn(to: before, capture: "foreground-return-\(cycle)")
        }
        #if targetEnvironment(simulator)
        if usesDuoDriver {
            // The temporary cover width can also clamp the expanded feed at the bottom.
            scroll.swipeUp()
            let bottom = try XCTUnwrap(waitForStableFrame(of: last, consecutiveSamples: 3))
            try verifyReturn(to: bottom)
        }
        #endif

        let home = rootTab("首页", in: app)
        XCTAssertTrue(waitForHittable(home, expected: true, timeout: 5))
        home.tap()
        XCTAssertTrue(changed.waitForExistence(timeout: 10))
        XCTAssertTrue(waitForHittable(changed, expected: true, timeout: 8))
    }

    func testFollowedForumWholeRowNavigatesWithoutGestureConflict() {
        let app = launchApp(account: "loggedIn")
        rootTab("我的", in: app).tap()
        XCTAssertTrue(app.buttons["关注的吧"].waitForExistence(timeout: 8))
        app.buttons["关注的吧"].tap()
        XCTAssertTrue(app.navigationBars["关注的吧"].waitForExistence(timeout: 8))

        let row = app.buttons.matching(identifier: "followed-forum-row").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()

        XCTAssertTrue(app.navigationBars["测试吧"].waitForExistence(timeout: 8))
        XCTAssertTrue(threadRows(in: app).firstMatch.waitForExistence(timeout: 8))

        middleSwipeRight(in: app)
        XCTAssertTrue(
            app.navigationBars["关注的吧"].waitForExistence(timeout: 5),
            "关注吧进入贴吧后右划只能返回关注吧列表"
        )
        middleSwipeRight(in: app)
        XCTAssertTrue(app.navigationBars["我的"].waitForExistence(timeout: 5))
    }

    func testAppearanceSettingWorksForGuestAndPersistsAcrossRelaunch() {
        let expectedSystemAppearance = UITraitCollection.current.userInterfaceStyle == .dark
            ? "深色"
            : "浅色"
        var app = launchApp()
        rootTab("我的", in: app).tap()

        let settingsEntry = app.descendants(matching: .any)["app-settings-entry"]
        XCTAssertTrue(settingsEntry.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForHittable(settingsEntry, expected: true, timeout: 5))
        settingsEntry.tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 8))
        XCTAssertTrue(waitForAppearance(expectedSystemAppearance, in: app))
        assertAppearanceHeaderLayout(in: app)

        let darkOption = appearanceOption("深色", in: app)
        XCTAssertTrue(darkOption.waitForExistence(timeout: 5))
        darkOption.tap()
        XCTAssertTrue(waitForAppearance("深色", in: app))
        attachScreenshot(named: "fixture-settings-dark")

        app.terminate()
        app = launchApp(resetAppearance: false)
        rootTab("我的", in: app).tap()
        XCTAssertTrue(app.descendants(matching: .any)["app-settings-entry"].waitForExistence(timeout: 8))
        app.descendants(matching: .any)["app-settings-entry"].tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 8))
        XCTAssertTrue(waitForAppearance("深色", in: app))

        let lightOption = appearanceOption("浅色", in: app)
        XCTAssertTrue(lightOption.waitForExistence(timeout: 5))
        lightOption.tap()
        XCTAssertTrue(waitForAppearance("浅色", in: app))

        let systemOption = appearanceOption("跟随系统", in: app)
        XCTAssertTrue(systemOption.waitForExistence(timeout: 5))
        systemOption.tap()
        XCTAssertTrue(waitForAppearance(expectedSystemAppearance, in: app))
    }

    func testAppearanceHeaderKeepsEffectiveModeTrailingAtAccessibilityXXXL() {
        let app = launchApp(additionalArguments: [
            "-UIPreferredContentSizeCategoryName",
            "UICTContentSizeCategoryAccessibilityXXXL"
        ])
        rootTab("我的", in: app).tap()

        let settingsEntry = app.descendants(matching: .any)["app-settings-entry"]
        XCTAssertTrue(revealBySwipingUp(settingsEntry, in: app, maxSwipes: 8))
        settingsEntry.tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 8))

        assertAppearanceHeaderLayout(in: app)
        attachScreenshot(named: "fixture-settings-appearance-header-axxxl")
        let system = appearanceOption("跟随系统", in: app)
        let light = appearanceOption("浅色", in: app)
        let dark = appearanceOption("深色", in: app)
        XCTAssertTrue(light.waitForExistence(timeout: 5))
        XCTAssertTrue(dark.waitForExistence(timeout: 5))
        for option in [system, light, dark] {
            assertMinimumTapTarget(option)
            XCTAssertEqual(option.frame.height, light.frame.height, accuracy: 3)
        }
        dark.tap()
        XCTAssertTrue(waitForAppearance("深色", in: app))
        XCTAssertTrue(dark.isSelected)
        XCTAssertEqual(system.frame.height, dark.frame.height, accuracy: 3)
        attachScreenshot(named: "fixture-settings-dark-axxxl")
    }

    func testReadingSettingsPersistAndApplyToNewThreadAndManualMedia() {
        var app = launchApp(scenario: "imageGesture")
        rootTab("我的", in: app).tap()

        let settingsEntry = app.descendants(matching: .any)["app-settings-entry"]
        XCTAssertTrue(revealBySwipingUp(settingsEntry, in: app, maxSwipes: 8))
        settingsEntry.tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 8))

        let readingEntry = app.buttons["settings-reading-entry"]
        XCTAssertTrue(revealBySwipingUp(readingEntry, in: app, maxSwipes: 4))
        readingEntry.tap()
        XCTAssertTrue(app.navigationBars["阅读设置"].waitForExistence(timeout: 8))

        let extraLarge = pickerOption(
            "特大",
            identifier: "reading-font-size-picker",
            in: app
        )
        let relaxed = pickerOption(
            "宽松",
            identifier: "reading-line-spacing-picker",
            in: app
        )
        XCTAssertTrue(revealBySwipingUp(extraLarge, in: app, maxSwipes: 2))
        extraLarge.tap()
        XCTAssertTrue(revealBySwipingUp(relaxed, in: app, maxSwipes: 2))
        relaxed.tap()
        XCTAssertTrue(app.descendants(matching: .any)["reading-typography-preview"].exists)

        let replySortPicker = app.segmentedControls["reading-reply-sort-picker"]
        XCTAssertTrue(revealBySwipingUp(replySortPicker, in: app, maxSwipes: 4))
        let descending = replySortPicker.buttons["倒序"]
        XCTAssertTrue(descending.waitForExistence(timeout: 2))
        descending.tap()

        let manual = pickerOption(
            "手动加载",
            identifier: "reading-media-loading-picker",
            exactLabel: false,
            in: app
        )
        XCTAssertTrue(revealBySwipingUp(manual, in: app, maxSwipes: 4))
        manual.tap()

        app.terminate()
        app = launchApp(
            scenario: "imageGesture",
            resetReadingPreferences: false
        )
        rootTab("我的", in: app).tap()
        let persistedSettingsEntry = app.descendants(matching: .any)["app-settings-entry"]
        XCTAssertTrue(revealBySwipingUp(persistedSettingsEntry, in: app, maxSwipes: 8))
        persistedSettingsEntry.tap()
        let persistedReadingEntry = app.buttons["settings-reading-entry"]
        XCTAssertTrue(revealBySwipingUp(persistedReadingEntry, in: app, maxSwipes: 4))
        persistedReadingEntry.tap()
        XCTAssertTrue(app.navigationBars["阅读设置"].waitForExistence(timeout: 8))
        let persistedExtraLarge = pickerOption(
            "特大",
            identifier: "reading-font-size-picker",
            in: app
        )
        XCTAssertTrue(revealBySwipingUp(persistedExtraLarge, in: app, maxSwipes: 2))
        XCTAssertTrue(persistedExtraLarge.isSelected)
        let persistedRelaxed = pickerOption(
            "宽松",
            identifier: "reading-line-spacing-picker",
            in: app
        )
        XCTAssertTrue(revealBySwipingUp(persistedRelaxed, in: app, maxSwipes: 2))
        XCTAssertTrue(persistedRelaxed.isSelected)
        let persistedReplySortPicker = app.segmentedControls["reading-reply-sort-picker"]
        XCTAssertTrue(revealBySwipingUp(persistedReplySortPicker, in: app, maxSwipes: 4))
        XCTAssertTrue(persistedReplySortPicker.buttons["倒序"].isSelected)
        let persistedManual = pickerOption(
            "手动加载",
            identifier: "reading-media-loading-picker",
            exactLabel: false,
            in: app
        )
        XCTAssertTrue(revealBySwipingUp(persistedManual, in: app, maxSwipes: 4))
        XCTAssertTrue(persistedManual.isSelected)

        rootTab("首页", in: app).tap()
        openFirstThread(in: app)
        let descendingSort = app.buttons["thread-reply-sort-1"]
        XCTAssertTrue(revealBySwipingUp(descendingSort, in: app, maxSwipes: 8))
        XCTAssertEqual(descendingSort.value as? String, "已选择")

        let inlineImage = visibleThreadInlineImage(in: app, searchingTowardTop: true)
        XCTAssertNotNil(inlineImage)
        XCTAssertEqual(inlineImage?.label, "加载图片")
        inlineImage?.tap()
        let loaded = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label BEGINSWITH %@", "查看"),
            object: inlineImage
        )
        XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 5), .completed)
        inlineImage?.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["full-screen-image-pager"]
                .waitForExistence(timeout: 8)
        )
        dismissFullScreenImageBySingleTap(in: app)

        // A saved reading position must still restore in deterministic floor
        // order even when the persisted default for new threads is descending.
        app.terminate()
        app = launchApp(
            scenario: "imageGesture",
            account: "loggedIn",
            additionalArguments: [
                "UITEST_SEED_LOCAL_THREAD_LIBRARY",
                "UITEST_SEED_ACCOUNT_COLLECTION"
            ],
            resetReadingPreferences: false
        )
        rootTab("我的", in: app).tap()
        let favoritesEntry = app.buttons["thread-favorites-entry"]
        XCTAssertTrue(revealBySwipingUp(favoritesEntry, in: app, maxSwipes: 8))
        favoritesEntry.tap()
        let favoriteRow = app.buttons["thread-favorite-row-1001"]
        XCTAssertTrue(favoriteRow.waitForExistence(timeout: 8))
        favoriteRow.tap()
        XCTAssertTrue(app.otherElements["restored-reading-banner"].waitForExistence(timeout: 5))
        let returnToTop = app.buttons["restored-reading-return-top"]
        XCTAssertTrue(returnToTop.waitForExistence(timeout: 5))
        returnToTop.tap()
        let ascendingSort = app.buttons["thread-reply-sort-0"]
        XCTAssertTrue(revealBySwipingUp(ascendingSort, in: app, maxSwipes: 8))
        XCTAssertEqual(ascendingSort.value as? String, "已选择")
    }

    func testFailedInlineImageRetryDoesNotOpenOrClosePreview() {
        let app = launchApp(scenario: "longContent")
        openFirstThread(in: app)

        let retry = buttonLabelContaining("图片加载失败", in: app, maxSwipes: 20)
        XCTAssertNotNil(retry)
        retry?.tap()

        XCTAssertFalse(app.descendants(matching: .any)["full-screen-image-pager"].exists)
        XCTAssertTrue(app.buttons["更多"].exists)
    }

    func testEmptyFilteredSearchKeepsControlsAvailable() {
        let app = launchApp()
        let searchField = openGlobalSearch(in: app)
        searchField.typeText("仅回复命中")
        searchField.typeText("\n")
        XCTAssertTrue(threadRows(in: app).firstMatch.waitForExistence(timeout: 8))

        let topicFilter = app.segmentedControls.buttons["主题"]
        XCTAssertTrue(waitForHittable(topicFilter, expected: true, timeout: 5))
        topicFilter.tap()
        XCTAssertTrue(app.staticTexts["没有结果"].waitForExistence(timeout: 8))

        let allFilter = app.segmentedControls.buttons["全部"]
        XCTAssertTrue(allFilter.exists)
        XCTAssertTrue(waitForHittable(allFilter, expected: true, timeout: 5))
        allFilter.tap()
        XCTAssertTrue(threadRows(in: app).firstMatch.waitForExistence(timeout: 8))
    }

    func testDeepReplyLinksLandOnTheRequestedFloorWithoutSwiping() {
        let app = launchApp(scenario: "deepReplyLinks", disableAnimations: false)
        openFirstThread(in: app)
        let close = app.buttons["external-route-close"]
        for (floor, postID) in [(18, 4016), (26, 4024)] {
            let link = app.links["打开第 \(floor) 楼"].firstMatch
            XCTAssertTrue(waitForHittable(link, expected: true, timeout: 6))
            link.tap()
            XCTAssertTrue(close.waitForExistence(timeout: 8))
            let target = app.descendants(matching: .any)
                .matching(identifier: "thread-like-button-\(postID)").firstMatch
            XCTAssertTrue(target.waitForExistence(timeout: 8))
            // Lazy rows may exist even if the target is far outside the window.
            // Allow the image above the reply to load before checking its header.
            RunLoop.current.run(until: Date().addingTimeInterval(1.8))
            let frame = target.frame
            let viewport = app.scrollViews["thread-detail-scroll-view"].firstMatch.frame
            attachScreenshot(named: "fixture-deep-link-\(floor)")
            XCTAssertGreaterThanOrEqual(frame.minY, close.frame.maxY)
            XCTAssertTrue(viewport.contains(frame), "第 \(floor) 楼不可见 \(frame)，视口 \(viewport)")
            XCTAssertLessThan(frame.minY, viewport.minY + viewport.height * 0.35)
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 6))
        }
    }

    func testReaderLinksOpenNativeThreadAndBrowserThenReturnToPost() {
        let app = launchApp(scenario: "readerLinks", disableAnimations: false)
        openFirstThread(in: app)
        let native = app.links["打开关联回复"].firstMatch
        XCTAssertTrue(waitForHittable(native, expected: true, timeout: 6))
        native.tap()
        let close = app.buttons["external-route-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 6))
        XCTAssertTrue(waitForLabelContaining("已定位搜索命中回复", in: app, maxSwipes: 3))
        attachScreenshot(named: "native-reader-link")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 6))
        let browser = app.links["普通网页"].firstMatch
        XCTAssertTrue(waitForHittable(browser, expected: true, timeout: 6))
        // The same URL must be immediately presentable again after dismissal.
        for attempt in 1...2 {
            openAndCloseReaderBrowser(browser, in: app, name: "reader-browser-\(attempt)")
            XCTAssertTrue(waitForHittable(native, expected: true, timeout: 6))
        }
    }

    func testSubpostBrowserReturnsToTheSameSheet() {
        let app = launchApp(scenario: "readerLinks", disableAnimations: false)
        openFirstThread(in: app)
        XCTAssertTrue(waitForElement(named: "查看全部2条回复", in: app, maxSwipes: 12))
        app.buttons["查看全部2条回复"].firstMatch.tap()
        let detail = app.navigationBars["2楼的回复(2条)"]
        XCTAssertTrue(detail.waitForExistence(timeout: 8))
        let link = app.links["楼中楼网页"].firstMatch
        XCTAssertTrue(waitForHittable(link, expected: true, timeout: 8))
        openAndCloseReaderBrowser(link, in: app, name: "subpost-browser")
        XCTAssertTrue(detail.exists)
        XCTAssertTrue(app.descendants(matching: .any)["thread-subpost-like-button-3001"].firstMatch.exists)
        let close = app.buttons["thread-subpost-done"]
        XCTAssertTrue(waitForHittable(close, expected: true, timeout: 6))
        close.tap()
        XCTAssertTrue(detail.waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.scrollViews["thread-detail-scroll-view"].exists)
    }

    private func openAndCloseReaderBrowser(_ link: XCUIElement, in app: XCUIApplication, name: String) {
        link.tap()
        // The sheet also has a 完成 button. It must still be present after
        // the remote browser closes, even when the two labels are identical.
        let done = app.buttons.matching(NSPredicate(
            format: "label IN %@ AND identifier != %@",
            ["完成", "Done", "关闭", "Close"], "thread-subpost-done"
        )).firstMatch
        // Wait for the remote toolbar to settle, then tap its visible center
        // once. XCTest's inferred tap point can land outside Safari on iOS 18.
        XCTAssertTrue(waitForHittable(done, expected: true, timeout: 8))
        XCTAssertNotNil(waitForStableFrame(of: done, consecutiveSamples: 3))
        attachScreenshot(named: name)
        done.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 8))
        XCTAssertTrue(waitForHittable(link, expected: true, timeout: 6))
    }

    func testPostHTTPSLinkExposesNativeLinkTrait() {
        let app = launchApp()
        openFirstThread(in: app)

        let link = app.links["百度贴吧 HTTPS 链接"]
        if link.waitForExistence(timeout: 5) == false || link.isHittable == false {
            for _ in 0..<20 {
                if link.exists, link.isHittable { break }
                app.swipeUp()
            }
        }
        XCTAssertTrue(link.exists)
        XCTAssertTrue(waitForHittable(link, expected: true, timeout: 5))
    }

    func testReplyFirstLineGlyphsRemainVisibleAfterScrollReuse() {
        let app = launchApp(scenario: "textClipping")
        openFirstThread(in: app)

        attachScreenshot(named: "text-clipping-top")
        let expectedReplies = [
            "翻译这段回复",
            "A\u{0301} E\u{0302} Ü",
            "A\u{0301}\u{0307}",
            "ภาษาไทย မြန်မာ",
            "首行含贴吧表情",
            "首行包含可点击用户名",
            "多行回复用于触发"
        ]
        let replyQuery = app.descendants(matching: .any).matching(identifier: "thread-reply-text")
        let visibleFrame = app.windows.firstMatch.frame

        for (index, fragment) in expectedReplies.enumerated() {
            let reply = replyQuery.matching(
                NSPredicate(
                    format: "label CONTAINS %@ OR value CONTAINS %@",
                    fragment,
                    fragment
                )
            ).firstMatch
            for _ in 0..<16 {
                if reply.exists, reply.frame.intersects(visibleFrame) { break }
                app.swipeUp()
            }
            XCTAssertTrue(reply.exists, "未找到回复夹具：\(fragment)")
            XCTAssertTrue(reply.frame.intersects(visibleFrame), "回复未滚动到可见区域：\(fragment)")
            XCTAssertGreaterThan(reply.frame.height, 0)
            attachScreenshot(named: "text-clipping-reply-\(index + 1)")
            assertRenderedTextContainsInk(
                reply,
                context: "回复夹具 \(fragment)"
            )
        }

        for _ in 0..<8 {
            app.swipeDown()
        }
        let reusedReply = replyQuery.matching(
            NSPredicate(
                format: "label CONTAINS %@ OR value CONTAINS %@",
                expectedReplies.last!,
                expectedReplies.last!
            )
        ).firstMatch
        for _ in 0..<20 {
            if reusedReply.exists, reusedReply.frame.intersects(visibleFrame) { break }
            app.swipeUp()
        }
        attachScreenshot(named: "text-clipping-after-reuse")
        XCTAssertTrue(reusedReply.exists)
        XCTAssertTrue(reusedReply.frame.intersects(visibleFrame))
        XCTAssertGreaterThan(reusedReply.frame.height, 0)
        assertRenderedTextContainsInk(
            reusedReply,
            context: "离屏复用后的末条回复"
        )
    }

    private func assertRenderedTextContainsInk(
        _ element: XCUIElement,
        context: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let image = element.screenshot().image
        guard let cgImage = image.cgImage,
              let providerData = cgImage.dataProvider?.data,
              let bytes = CFDataGetBytePtr(providerData) else {
            XCTFail("\(context)：无法读取文字截图像素", file: file, line: line)
            return
        }

        let width = cgImage.width
        let height = cgImage.height
        let bytesPerPixel = cgImage.bitsPerPixel / 8
        guard width > 2, height > 2, bytesPerPixel >= 3 else {
            XCTFail("\(context)：文字截图像素格式异常", file: file, line: line)
            return
        }

        func components(x: Int, y: Int) -> (Int, Int, Int) {
            let offset = y * cgImage.bytesPerRow + x * bytesPerPixel
            return (
                Int(bytes[offset]),
                Int(bytes[offset + 1]),
                Int(bytes[offset + 2])
            )
        }

        let firstBackground = components(x: 0, y: 0)
        let secondBackground = components(x: width - 1, y: 0)
        let background = (
            (firstBackground.0 + secondBackground.0) / 2,
            (firstBackground.1 + secondBackground.1) / 2,
            (firstBackground.2 + secondBackground.2) / 2
        )

        var firstInkRow: Int?
        rowSearch: for y in 0..<height {
            for x in 0..<width {
                let pixel = components(x: x, y: y)
                let distance = abs(pixel.0 - background.0)
                    + abs(pixel.1 - background.1)
                    + abs(pixel.2 - background.2)
                if distance >= 90 {
                    firstInkRow = y
                    break rowSearch
                }
            }
        }

        guard let firstInkRow else {
            XCTFail("\(context)：截图中没有检测到文字像素", file: file, line: line)
            return
        }
        XCTAssertLessThan(
            firstInkRow,
            height,
            "\(context)：实际文字没有出现在元素截图内",
            file: file,
            line: line
        )
    }

    private func assertScreenshotsVisuallyMatch(
        _ expected: UIImage,
        _ actual: UIImage,
        context: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let expectedImage = expected.cgImage,
              let rawActualImage = actual.cgImage else {
            XCTFail("\(context)：无法读取截图", file: file, line: line)
            return
        }
        let widthDelta = abs(expectedImage.width - rawActualImage.width)
        let heightDelta = abs(expectedImage.height - rawActualImage.height)
        guard widthDelta <= 2, heightDelta <= 2 else {
            XCTFail(
                "\(context)：截图尺寸明显变化（"
                    + "\(expectedImage.width)×\(expectedImage.height) → "
                    + "\(rawActualImage.width)×\(rawActualImage.height)）",
                file: file,
                line: line
            )
            return
        }
        let actualImage: CGImage
        if widthDelta == 0, heightDelta == 0 {
            actualImage = rawActualImage
        } else {
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            guard let rendererContext = CGContext(
                data: nil,
                width: expectedImage.width,
                height: expectedImage.height,
                bitsPerComponent: 8,
                bytesPerRow: expectedImage.width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                XCTFail("\(context)：无法统一截图像素尺寸", file: file, line: line)
                return
            }
            rendererContext.interpolationQuality = .high
            rendererContext.draw(
                rawActualImage,
                in: CGRect(
                    x: 0,
                    y: 0,
                    width: expectedImage.width,
                    height: expectedImage.height
                )
            )
            guard let normalizedImage = rendererContext.makeImage() else {
                XCTFail("\(context)：无法生成同尺寸截图", file: file, line: line)
                return
            }
            actualImage = normalizedImage
        }
        guard
              let expectedData = expectedImage.dataProvider?.data,
              let actualData = actualImage.dataProvider?.data,
              let expectedBytes = CFDataGetBytePtr(expectedData),
              let actualBytes = CFDataGetBytePtr(actualData) else {
            XCTFail("\(context)：无法读取同尺寸截图", file: file, line: line)
            return
        }

        let expectedBytesPerPixel = expectedImage.bitsPerPixel / 8
        let actualBytesPerPixel = actualImage.bitsPerPixel / 8
        guard expectedBytesPerPixel >= 3, actualBytesPerPixel >= 3 else {
            XCTFail("\(context)：截图像素格式异常", file: file, line: line)
            return
        }

        var differenceTotal = 0
        var changedPixelCount = 0
        var sampledPixelCount = 0
        for y in stride(from: 0, to: expectedImage.height, by: 2) {
            for x in stride(from: 0, to: expectedImage.width, by: 2) {
                let expectedOffset = y * expectedImage.bytesPerRow + x * expectedBytesPerPixel
                let actualOffset = y * actualImage.bytesPerRow + x * actualBytesPerPixel
                let difference = (0..<3).reduce(0) { result, component in
                    result + abs(
                        Int(expectedBytes[expectedOffset + component])
                            - Int(actualBytes[actualOffset + component])
                    )
                }
                differenceTotal += difference
                changedPixelCount += difference >= 60 ? 1 : 0
                sampledPixelCount += 1
            }
        }

        let meanDifference = Double(differenceTotal) / Double(max(sampledPixelCount * 3, 1))
        let changedFraction = Double(changedPixelCount) / Double(max(sampledPixelCount, 1))
        XCTAssertLessThan(meanDifference, 8, "\(context)：平均像素偏差过大", file: file, line: line)
        XCTAssertLessThan(changedFraction, 0.08, "\(context)：图片内容出现明显错位", file: file, line: line)
    }

    func testReduceMotionKeepsRefreshIndicatorStatic() throws {
        guard UIAccessibility.isReduceMotionEnabled else {
            throw XCTSkip("仅在已启用 Reduce Motion 的设备矩阵中运行。")
        }
        // Leave animation enabled in the app so the system preference is the
        // only reason for the indicator to stop rotating.
        let app = launchApp(
            scenario: "refreshUpdate",
            additionalArguments: ["UITEST_EXTENDED_REFRESH_ANIMATION"],
            disableAnimations: false
        )
        let firstRow = threadRows(in: app).firstMatch
        XCTAssertTrue(firstRow.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForHittable(app.buttons["home-search-button"], expected: true, timeout: 5))
        // Drag in the app's stable coordinate space. A target beyond the
        // bottom of a moving row depends on both its height and its offset.
        let start = app.coordinate(withNormalizedOffset: .zero).withOffset(
            CGVector(dx: app.frame.width / 2, dy: firstRow.frame.minY - app.frame.minY + 36)
        )
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 144)))

        let indicator = app.descendants(matching: .any)["home-refresh-animation"]
        guard indicator.waitForExistence(timeout: 2) else {
            XCTFail("减弱动态效果开启时仍应显示灰色加载符号")
            return
        }
        let initialFrame = indicator.frame
        let initialImage = indicator.screenshot().image
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        XCTAssertEqual(indicator.frame, initialFrame, "Reduce Motion 下加载符号不得位移")
        assertScreenshotsVisuallyMatch(
            initialImage,
            indicator.screenshot().image,
            context: "Reduce Motion 下加载符号应保持静态"
        )
    }

    func testForumListMediaOpensPreviewAndWholeRowOpensThread() {
        let app = launchApp(scenario: "forumPinned")
        rootTab("进吧", in: app).tap()
        let forumField = app.textFields["输入吧名"]
        XCTAssertTrue(forumField.waitForExistence(timeout: 8))
        forumField.tap()
        forumField.typeText("测试\n")

        XCTAssertTrue(app.navigationBars["测试吧"].waitForExistence(timeout: 8))
        XCTAssertFalse(
            app.searchFields.firstMatch.exists,
            "吧页不应再显示顶部搜索栏"
        )
        XCTAssertTrue(app.buttons["搜索本吧"].exists)
        XCTAssertTrue(waitForHittable(app.buttons["搜索本吧"], expected: true, timeout: 5))
        // iOS 18 can report the outer SwiftUI Menu as non-hittable even
        // when its inner button accepts the tap. Verify the actual actions.
        let more = app.buttons["forum-more-menu"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        XCTAssertTrue(app.frame.contains(more.frame))
        more.tap()
        let refresh = app.buttons["刷新"]
        XCTAssertTrue(refresh.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["屏蔽测试吧"].exists)
        refresh.tap()
        XCTAssertTrue(refresh.waitForNonExistence(timeout: 5))

        let pinnedThread = app.buttons["默认折叠的置顶测试帖"]
        XCTAssertFalse(pinnedThread.exists, "置顶内容默认必须折叠")
        let pinnedToggle = app.buttons["forum-pinned-threads-toggle"]
        XCTAssertTrue(pinnedToggle.waitForExistence(timeout: 5))
        XCTAssertEqual(pinnedToggle.label, "展开1条置顶内容")
        pinnedToggle.tap()
        XCTAssertTrue(pinnedThread.waitForExistence(timeout: 5))
        XCTAssertEqual(pinnedToggle.label, "收起1条置顶内容")
        pinnedToggle.tap()
        XCTAssertTrue(pinnedThread.waitForNonExistence(timeout: 5))

        let row = threadRows(in: app).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        let media = app.buttons["media-item-image-1001-1"]
        XCTAssertTrue(media.waitForExistence(timeout: 5))
        XCTAssertTrue(
            media.label.hasPrefix("帖子图片"),
            "吧页媒体点开的是图片，VoiceOver 不能再说要进入帖子"
        )
        media.tap()
        let pager = app.descendants(matching: .any)["full-screen-image-pager"]
        XCTAssertTrue(pager.waitForExistence(timeout: 8), "吧页点击图片应打开全屏预览")
        dismissFullScreenImageBySingleTap(in: app)
        XCTAssertTrue(pager.waitForNonExistence(timeout: 5))

        row.tap()
        XCTAssertTrue(app.buttons["更多"].waitForExistence(timeout: 8))
    }

    func testForumManualMediaLoadsBeforeOpeningPreview() {
        let app = launchApp(
            scenario: "imageGesture",
            additionalArguments: ["UITEST_READING_MEDIA_MANUAL"]
        )
        rootTab("进吧", in: app).tap()
        let forumField = app.textFields["输入吧名"]
        XCTAssertTrue(forumField.waitForExistence(timeout: 8))
        forumField.tap()
        forumField.typeText("测试\n")
        XCTAssertTrue(app.navigationBars["测试吧"].waitForExistence(timeout: 8))

        let media = app.buttons["media-item-image-1001-1"]
        XCTAssertTrue(media.waitForExistence(timeout: 8))
        XCTAssertTrue(media.label.hasPrefix("加载帖子图片"))
        media.tap()
        XCTAssertTrue(app.navigationBars["测试吧"].exists)
        XCTAssertFalse(app.buttons["thread-favorite-button"].exists)

        let loaded = XCTNSPredicateExpectation(
            predicate: NSPredicate(
                format: "NOT (label BEGINSWITH %@) AND NOT (label BEGINSWITH %@)",
                "加载帖子图片",
                "正在加载帖子图片"
            ),
            object: media
        )
        XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 5), .completed)
        XCTAssertTrue(media.label.hasPrefix("帖子图片"))
        media.tap()
        let pager = app.descendants(matching: .any)["full-screen-image-pager"]
        XCTAssertTrue(pager.waitForExistence(timeout: 8), "加载完成后点击图片应打开全屏预览")
        dismissFullScreenImageBySingleTap(in: app)
        XCTAssertTrue(pager.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["测试吧"].exists)
    }

    func testForumLatestMenuSwitchesReplyPublishAndFeaturedCategories() {
        let app = launchApp(scenario: "forumCategories")
        rootTab("进吧", in: app).tap()
        let forumField = app.textFields["输入吧名"]
        XCTAssertTrue(forumField.waitForExistence(timeout: 8))
        forumField.tap()
        forumField.typeText("测试\n")

        XCTAssertTrue(app.navigationBars["测试吧"].waitForExistence(timeout: 8))
        let latestMenu = app.buttons["forum-category-latest-menu"]
        let featured = app.descendants(matching: .any)["forum-category-featured"]
        for control in [latestMenu, featured] {
            XCTAssertTrue(control.waitForExistence(timeout: 5))
            XCTAssertTrue(waitForHittable(control, expected: true, timeout: 5))
            assertMinimumTapTarget(control)
        }
        let categoryPicker = app.otherElements["forum-category-picker"]
        XCTAssertTrue(categoryPicker.waitForExistence(timeout: 5))
        assertMinimumTapTarget(categoryPicker)
        XCTAssertLessThanOrEqual(
            categoryPicker.frame.height,
            46,
            "默认字号下分类栏应保持紧凑，不再占据大块竖向空间"
        )

        XCTAssertTrue(
            app.buttons["回复时间分类测试帖"].waitForExistence(timeout: 8),
            "吧页首次进入应默认按回复时间加载最新页签"
        )
        XCTAssertTrue(
            app.staticTexts["刚刚回复"].waitForExistence(timeout: 5),
            "回复时间排序应明确展示最后回复时间"
        )

        let forumScrollView = app.scrollViews["forum-threads-scroll-view"]
        XCTAssertTrue(forumScrollView.waitForExistence(timeout: 5))
        // Drive the list through the same distance in both directions. A
        // synthesized flick can stop while the category bar is still visible.
        let lower = forumScrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.66))
        let upper = forumScrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.34))
        lower.press(forDuration: 0.05, thenDragTo: upper, withVelocity: 650, thenHoldForDuration: 0.2)
        XCTAssertTrue(
            waitForHittable(latestMenu, expected: false, timeout: 5),
            "最新分类应随帖子列表上滑离开可视区域"
        )
        XCTAssertTrue(
            waitForHittable(featured, expected: false, timeout: 5),
            "精华分类应随帖子列表上滑离开可视区域"
        )
        upper.press(forDuration: 0.05, thenDragTo: lower, withVelocity: 650, thenHoldForDuration: 0.2)
        XCTAssertTrue(
            waitForHittable(latestMenu, expected: true, timeout: 5),
            "回到顶部后应重新显示最新分类"
        )
        XCTAssertTrue(
            waitForHittable(featured, expected: true, timeout: 5),
            "回到顶部后应重新显示精华分类"
        )

        latestMenu.tap()
        let publishTime = app.buttons["发帖时间排序"]
        XCTAssertTrue(publishTime.waitForExistence(timeout: 5))
        publishTime.tap()
        XCTAssertTrue(
            app.buttons["发帖时间分类测试帖"].waitForExistence(timeout: 8),
            "最新菜单选择发帖时间后应提交并展示对应响应"
        )
        XCTAssertTrue(
            app.staticTexts["12分钟前发布"].waitForExistence(timeout: 5),
            "发帖时间排序应展示创建时间而不是最后回复时间"
        )
        XCTAssertFalse(app.buttons["回复时间分类测试帖"].exists)

        featured.tap()
        XCTAssertTrue(
            app.buttons["精华分类测试帖"].waitForExistence(timeout: 8),
            "切换到精华后应提交并展示精华分类响应"
        )
        XCTAssertFalse(app.buttons["发帖时间分类测试帖"].exists)

        latestMenu.tap()
        let replyTime = app.buttons["回复时间排序"]
        XCTAssertTrue(replyTime.waitForExistence(timeout: 5))
        replyTime.tap()
        XCTAssertTrue(
            app.buttons["回复时间分类测试帖"].waitForExistence(timeout: 8),
            "从精华返回最新并选择回复时间后应恢复对应内容"
        )
        XCTAssertFalse(app.buttons["精华分类测试帖"].exists)
    }

    func testForumCategoryRaceKeepsOnlyLatestSelection() {
        let app = launchApp(scenario: "forumCategoryRace")
        rootTab("进吧", in: app).tap()
        let forumField = app.textFields["输入吧名"]
        XCTAssertTrue(forumField.waitForExistence(timeout: 8))
        forumField.tap()
        forumField.typeText("测试\n")

        XCTAssertTrue(app.navigationBars["测试吧"].waitForExistence(timeout: 8))
        let latestMenu = app.buttons["forum-category-latest-menu"]
        let featured = app.descendants(matching: .any)["forum-category-featured"]
        XCTAssertTrue(latestMenu.waitForExistence(timeout: 5))
        XCTAssertTrue(featured.waitForExistence(timeout: 5))

        // Initial 回复时间 is deliberately slow; 发帖时间 is slower than精华.
        // The final selection must win even when both cancelled responses arrive.
        latestMenu.tap()
        let publishTime = app.buttons["发帖时间排序"]
        XCTAssertTrue(publishTime.waitForExistence(timeout: 5))
        publishTime.tap()
        XCTAssertTrue(
            publishTime.waitForNonExistence(timeout: 3),
            "系统排序菜单应先完成收起，再点击底层精华分类"
        )
        XCTAssertTrue(waitForHittable(featured, expected: true, timeout: 5))
        featured.tap()
        XCTAssertTrue(
            app.buttons["精华分类测试帖"].waitForExistence(timeout: 5),
            "快速切换后应先提交最终选择的精华响应"
        )
        RunLoop.current.run(until: Date().addingTimeInterval(1.2))
        XCTAssertTrue(app.buttons["精华分类测试帖"].exists)
        XCTAssertFalse(app.buttons["发帖时间分类测试帖"].exists)
        XCTAssertFalse(app.buttons["回复时间分类测试帖"].exists)
    }

    func testForumToolbarSearchRefreshAndBlockBehaviors() {
        let app = launchApp(scenario: "emptyThenSuccess")
        rootTab("进吧", in: app).tap()
        let forumField = app.textFields["输入吧名"]
        XCTAssertTrue(forumField.waitForExistence(timeout: 8))
        forumField.tap()
        forumField.typeText("测试\n")
        XCTAssertTrue(app.navigationBars["测试吧"].waitForExistence(timeout: 8))

        for iteration in 0..<6 {
            let forumSearch = app.buttons["搜索本吧"]
            XCTAssertTrue(forumSearch.waitForExistence(timeout: 5))
            XCTAssertTrue(waitForHittable(forumSearch, expected: true, timeout: 5))
            forumSearch.tap()

            let searchNavigationBar = app.navigationBars["测试吧搜索"]
            XCTAssertTrue(searchNavigationBar.waitForExistence(timeout: 8))
            XCTAssertTrue(app.textFields["search-input"].exists)
            let backButton = searchNavigationBar.buttons.firstMatch
            XCTAssertTrue(
                backButton.waitForExistence(timeout: 5)
                    && waitForHittable(backButton, expected: true, timeout: 5),
                "第\(iteration + 1)次进入吧内搜索后应存在系统返回按钮"
            )
            backButton.tap()

            XCTAssertTrue(
                app.navigationBars["测试吧"].waitForExistence(timeout: 8),
                "第\(iteration + 1)次退出搜索后应只回到当前贴吧"
            )
            XCTAssertTrue(
                app.scrollViews["forum-threads-scroll-view"].waitForExistence(timeout: 5),
                "第\(iteration + 1)次退出搜索后应保留帖子列表"
            )
            XCTAssertFalse(app.textFields["输入吧名"].isHittable, "不得越级返回进吧根页")
        }

        let moreMenu = app.buttons["forum-more-menu"]
        moreMenu.tap()
        let refresh = app.buttons["刷新"]
        XCTAssertTrue(refresh.waitForExistence(timeout: 5))
        refresh.tap()
        XCTAssertTrue(threadRows(in: app).firstMatch.waitForExistence(timeout: 8))

        moreMenu.tap()
        let blockForum = app.buttons["屏蔽测试吧"]
        XCTAssertTrue(blockForum.waitForExistence(timeout: 5))
        blockForum.tap()
        XCTAssertTrue(app.navigationBars["进吧"].waitForExistence(timeout: 8))
        XCTAssertFalse(
            app.buttons["测试吧"].exists,
            "屏蔽当前贴吧并退出后，最近访问列表也不应继续展示该吧"
        )
    }

    func testSwitchingToHomeDoesNotTriggerReselectRefresh() {
        let app = launchApp(scenario: "refreshUpdate", account: "loggedIn", disableAnimations: false)
        let original = app.buttons["确定性主帖：回复筛选与媒体布局"]
        XCTAssertTrue(original.waitForExistence(timeout: 30))
        for _ in 0..<3 {
            // One tap per switch, including the first interaction after launch.
            rootTab("进吧", in: app).tap()
            XCTAssertTrue(app.navigationBars["进吧"].waitForExistence(timeout: 8))
            XCTAssertTrue(app.buttons.matching(identifier: "forum-hub-forum-row").firstMatch.waitForExistence(timeout: 8))
            rootTab("首页", in: app).tap()
            XCTAssertTrue(original.waitForExistence(timeout: 8))
            XCTAssertTrue(original.isHittable)
            XCTAssertFalse(app.descendants(matching: .any)["home-refresh-animation"].exists)
            XCTAssertFalse(app.buttons["下拉刷新已更新"].exists)
        }
    }

    func testIPadTabBarBlankSpaceDoesNotSelectOrRefreshHome() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("仅在 iPad 设备矩阵中运行。")
        }
        let app = launchApp()
        rootTab("进吧", in: app).tap()
        XCTAssertTrue(app.navigationBars["进吧"].waitForExistence(timeout: 8))

        let tabElements = ["首页", "进吧", "我的"].map { rootTab($0, in: app) }
        XCTAssertTrue(tabElements.allSatisfy(\.exists))
        let leadingX = tabElements.map(\.frame.minX).min() ?? 0
        XCTAssertGreaterThan(leadingX, 24)
        let tabY = tabElements.map(\.frame.midY).reduce(0, +) / CGFloat(tabElements.count)
        let appFrame = app.frame
        app.coordinate(withNormalizedOffset: CGVector(
            dx: max(2, leadingX - 20) / appFrame.width,
            dy: tabY / appFrame.height
        )).tap()

        XCTAssertTrue(app.navigationBars["进吧"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["home-refresh-animation"].exists)
    }

    func testIPadHomeThreadTitleAndSummaryBothOpenDetail() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("仅在 iPad 设备矩阵中运行。")
        }
        let app = launchApp()
        var openArea = app.descendants(matching: .any).matching(identifier: "thread-open-area").firstMatch
        XCTAssertTrue(openArea.waitForExistence(timeout: 8))

        openArea.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.2)).tap()
        XCTAssertTrue(app.buttons["更多"].waitForExistence(timeout: 8))

        let backButton = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(waitForHittable(backButton, expected: true, timeout: 5))
        backButton.tap()

        openArea = app.descendants(matching: .any).matching(identifier: "thread-open-area").firstMatch
        XCTAssertTrue(openArea.waitForExistence(timeout: 8))
        openArea.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.82)).tap()
        XCTAssertTrue(app.buttons["更多"].waitForExistence(timeout: 8))
    }

    func testIPadLandscapeReaderListUsesAvailableWidth() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("仅在 iPad 设备矩阵中运行。")
        }
        addTeardownBlock {
            XCUIDevice.shared.orientation = .portrait
        }
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launchApp()

        let firstThreadRow = threadRows(in: app).firstMatch
        XCTAssertTrue(firstThreadRow.waitForExistence(timeout: 8))
        let appFrame = app.frame
        XCTAssertGreaterThan(
            appFrame.width,
            appFrame.height,
            "iPad 横屏布局测试必须在横屏窗口中运行"
        )
        XCTAssertGreaterThanOrEqual(
            firstThreadRow.frame.width,
            appFrame.width * 0.35,
            "iPad 横屏帖子行应使用足够的横向空间展示标题"
        )
        XCTAssertLessThan(
            firstThreadRow.frame.maxX,
            appFrame.midX,
            "左侧帖子列表不能挤占右侧详情栏"
        )
    }

    func testIPadForumThreadOpensSharedDetailInsteadOfLeadingLocalStack() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("仅在 iPad 设备矩阵中运行。")
        }
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launchApp()
        XCTAssertNotNil(waitForStableFrame(of: app, matching: { $0.width > $0.height && $0.width >= 760 }))
        // The top tab strip can appear while the split view is still being installed.
        XCTAssertTrue(threadRows(in: app).firstMatch.waitForExistence(timeout: 8))
        let forums = rootTab("进吧", in: app)
        XCTAssertTrue(waitForHittable(forums, expected: true, timeout: 5))
        forums.tap()

        let forumField = app.textFields["输入吧名"]
        XCTAssertTrue(forumField.waitForExistence(timeout: 8))
        forumField.tap()
        forumField.typeText("测试\n")
        XCTAssertTrue(app.navigationBars["测试吧"].waitForExistence(timeout: 8))

        let placeholder = app.descendants(matching: .any)["split-detail-placeholder"]
        XCTAssertTrue(placeholder.waitForExistence(timeout: 5))
        let openArea = app.descendants(matching: .any)
            .matching(identifier: "thread-open-area")
            .firstMatch
        XCTAssertTrue(openArea.waitForExistence(timeout: 8))
        openArea.tap()

        let detailToolbarButton = app.buttons["thread-favorite-button"]
        XCTAssertTrue(detailToolbarButton.waitForExistence(timeout: 8))
        XCTAssertFalse(
            placeholder.isHittable,
            "帖子必须覆盖共享 detail 的占位页"
        )
        XCTAssertGreaterThan(
            detailToolbarButton.frame.midX,
            app.frame.midX,
            "帖子工具栏必须位于 iPad 右侧共享 detail，而不是压入左侧局部栈"
        )
        XCTAssertTrue(
            openArea.isHittable,
            "打开共享 detail 后左栏帖子列表必须继续可操作"
        )
        XCTAssertTrue(
            app.navigationBars["测试吧"].exists,
            "打开共享 detail 后左栏贴吧列表必须继续保留"
        )
    }

    private func launchApp(
        scenario: String = "success",
        account: String? = nil,
        additionalArguments: [String] = [],
        additionalEnvironment: [String: String] = [:],
        resetAppearance: Bool = true,
        resetReadingPreferences: Bool = true,
        disableAnimations: Bool = true
    ) -> XCUIApplication {
        // A previous interrupted rotation may leave the phone in landscape
        // even after XCTest relaunches its runner. iPad scenarios choose their
        // own initial orientation. On Duo only the host drives both sensors.
        if UIDevice.current.userInterfaceIdiom == .phone && !usesDuoDriver {
            XCUIDevice.shared.orientation = .portrait
        }
        let app = XCUIApplication()
        var launchArguments = [
            "UITEST_USE_FIXTURES",
            "UITEST_RESET_SEARCH_HISTORY",
            "UITEST_RESET_BROWSING_HISTORY",
            "UITEST_RESET_RECENT_FORUMS",
            "UITEST_RESET_LOCAL_THREAD_LIBRARY",
            "UITEST_RESET_BLOCKLIST",
            "UITEST_RESET_FORUM_THREAD_SORT"
        ]
        if disableAnimations {
            launchArguments.append("UITEST_DISABLE_ANIMATIONS")
        }
        if resetAppearance {
            launchArguments.append("UITEST_RESET_APPEARANCE")
        }
        if resetReadingPreferences {
            launchArguments.append("UITEST_RESET_READING_PREFERENCES")
        }
        app.launchArguments = launchArguments + additionalArguments
        app.launchEnvironment["TIEBAPURE_FIXTURE_SCENARIO"] = scenario
        for (key, value) in additionalEnvironment {
            app.launchEnvironment[key] = value
        }
        if let account {
            app.launchEnvironment["TIEBAPURE_FIXTURE_ACCOUNT"] = account
        }
        app.launch()
        if additionalArguments.contains("UITEST_IMAGE_VIEWER") {
            // Present from an interactive window, just as a reader does.
            let source = app.buttons["image-viewer-source-image"]
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 8))
            XCTAssertNotNil(waitForStableFrame(of: source))
            XCTAssertTrue(waitForHittable(source, expected: true, timeout: 8))
            if additionalArguments.contains("UICTContentSizeCategoryAccessibilityXXXL") {
                let capture = XCUIScreen.main.screenshot()
                let attachment = XCTAttachment(screenshot: capture)
                attachment.name = "fixture-thumbnail-before-preview-axxxl"
                attachment.lifetime = .keepAlways
                add(attachment)
                let center = CGPoint(x: source.frame.midX, y: source.frame.midY)
                if let color = screenshotRGB(capture.image, atScreenPoint: center, screenFrame: app.frame) {
                    // The fixture has a saturated blue center, even in dark mode.
                    let channels = [color.red, color.green, color.blue]
                    XCTAssertGreaterThan((channels.max() ?? 0) - (channels.min() ?? 0), 80, "缩略图中心为空白")
                } else {
                    XCTFail("无法读取缩略图中心像素")
                }
            }
            source.tap()
        }
        return app
    }

    private func waitForSwitch(
        _ toggle: XCUIElement,
        value: String,
        timeout: TimeInterval = 5
    ) -> Bool {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", value),
            object: toggle
        )
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    private func assertReplyComposer(
        navigationTitle: String,
        prompt: String,
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(
            app.navigationBars[navigationTitle].waitForExistence(timeout: 8),
            "点击纯文本后应打开 \(navigationTitle) 编辑器",
            file: file,
            line: line
        )
        XCTAssertTrue(
            app.staticTexts[prompt].waitForExistence(timeout: 5),
            "编辑器回复目标不正确：\(prompt)",
            file: file,
            line: line
        )
        XCTAssertTrue(
            app.textViews["正文内容"].waitForExistence(timeout: 5),
            "回复编辑器必须显示正文输入区",
            file: file,
            line: line
        )
    }

    private func diagnosticMetric(_ name: String, from value: String) -> Int? {
        value.split(separator: ";").compactMap { component -> Int? in
            let parts = component.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, parts[0] == Substring(name) else { return nil }
            return Int(parts[1])
        }.first
    }

    private func waitForStableFrame(
        of element: XCUIElement,
        timeout: TimeInterval = 10,
        consecutiveSamples: Int = 5,
        tolerance: CGFloat = 0.5,
        matching matches: (CGRect) -> Bool = { _ in true }
    ) -> CGRect? {
        // On a loaded simulator just two AX snapshots can take over 20 s.
        // Allow one bounded sampling window, without relaxing the number of
        // consecutive matching frames or the caller's geometry checks.
        let effectiveTimeout = max(timeout, TimeInterval(max(consecutiveSamples, 1)) * 2)
        guard element.waitForExistence(timeout: effectiveTimeout) else {
            return nil
        }

        let deadline = Date().addingTimeInterval(effectiveTimeout)
        let snapshotDeadline = deadline.addingTimeInterval(60)
        var previousFrame: CGRect?
        var stableSamples = 0
        var samples = 0

        while Date() < deadline || (samples < consecutiveSamples && Date() < snapshotDeadline) {
            samples += 1
            // Reading `exists` and `frame` separately forces two accessibility
            // snapshots per sample. A non-renderable frame is sufficient to
            // detect a temporarily missing/replaced element with one snapshot.
            let frame = element.frame
            // A stable portrait frame can still be reported while rotation is pending.
            guard frame.isNull == false,
                  frame.isInfinite == false,
                  frame.isEmpty == false,
                  matches(frame) else {
                previousFrame = nil
                stableSamples = 0
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
                continue
            }

            if let previousFrame,
               abs(frame.minX - previousFrame.minX) <= tolerance,
               abs(frame.minY - previousFrame.minY) <= tolerance,
               abs(frame.width - previousFrame.width) <= tolerance,
               abs(frame.height - previousFrame.height) <= tolerance {
                stableSamples += 1
            } else {
                stableSamples = 1
            }
            if stableSamples >= consecutiveSamples {
                return frame
            }
            previousFrame = frame
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        return nil
    }

    private func waitForAppearance(_ appearance: String, in app: XCUIApplication) -> Bool {
        let effectiveMode = app.descendants(matching: .any)["appearance-effective-mode"]
        let predicate = NSPredicate(format: "label CONTAINS %@", appearance)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: effectiveMode)
        return XCTWaiter.wait(for: [expectation], timeout: 5) == .completed
    }

    private func assertAppearanceHeaderLayout(
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let title = app.descendants(matching: .any)["appearance-section-title"]
        let effectiveMode = app.descendants(matching: .any)["appearance-effective-mode"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertTrue(effectiveMode.waitForExistence(timeout: 5), file: file, line: line)

        let titleFrame = title.frame
        let effectiveFrame = effectiveMode.frame
        XCTAssertGreaterThan(effectiveFrame.minX, titleFrame.maxX, file: file, line: line)
        XCTAssertEqual(titleFrame.midY, effectiveFrame.midY, accuracy: 4, file: file, line: line)
        XCTAssertLessThanOrEqual(effectiveFrame.maxX, app.frame.maxX - 12, file: file, line: line)
        XCTAssertGreaterThan(effectiveFrame.height, 0, file: file, line: line)

        let firstOption = appearanceOption("跟随系统", in: app)
        XCTAssertTrue(firstOption.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertGreaterThan(firstOption.frame.minY, max(titleFrame.maxY, effectiveFrame.maxY), file: file, line: line)
    }

    private func waitForLikeState(
        _ button: XCUIElement,
        label: String,
        count: Int
    ) -> Bool {
        let predicate = NSPredicate(
            format: "label == %@ AND value == %@",
            label,
            "当前\(count)个赞"
        )
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: button)
        return XCTWaiter.wait(for: [expectation], timeout: 5) == .completed
    }

    private func waitForValueContaining(
        _ text: String,
        on element: XCUIElement,
        timeout: TimeInterval
    ) -> Bool {
        let predicate = NSPredicate(format: "value CONTAINS %@", text)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    private func assertNavigationTitle(
        _ title: XCUIElement,
        staysInside navigationBar: XCUIElement,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let titleFrame = title.frame
        let navigationFrame = navigationBar.frame.insetBy(dx: -1, dy: -1)
        XCTAssertFalse(titleFrame.isEmpty, "导航标题必须保持可见", file: file, line: line)
        XCTAssertTrue(
            navigationFrame.contains(titleFrame),
            "导航标题必须完整位于导航栏内，不能在滚动或刷新后错位或被裁切",
            file: file,
            line: line
        )
    }

    private func visibleLevelBadge(authorID: Int64, in app: XCUIApplication) -> XCUIElement {
        let badge = app.descendants(matching: .any)["thread-user-level-badge-\(authorID)"]
        if badge.waitForExistence(timeout: 5) == false || badge.isHittable == false {
            for _ in 0..<12 {
                if badge.exists, badge.isHittable { break }
                app.swipeUp()
            }
        }
        XCTAssertTrue(badge.exists)
        XCTAssertTrue(waitForHittable(badge, expected: true, timeout: 5))
        return badge
    }

    private func assertAuthorIdentityIsSingleRow(
        authorID: Int64,
        isMainPost: Bool,
        includesThreadAuthorBadge: Bool = false,
        in app: XCUIApplication
    ) {
        let nameIdentifier = isMainPost ? "thread-main-user-name" : "thread-user-name-\(authorID)"
        let name = app.descendants(matching: .any)[nameIdentifier]
        let badge = app.descendants(matching: .any)["thread-user-level-badge-\(authorID)"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertTrue(badge.waitForExistence(timeout: 5))
        XCTAssertEqual(
            name.frame.midY,
            badge.frame.midY,
            accuracy: 2,
            "用户名和贴吧等级徽章必须保持在同一行"
        )
        if includesThreadAuthorBadge {
            let threadAuthorBadge = app.descendants(matching: .any)["thread-author-badge-\(authorID)"]
            XCTAssertTrue(threadAuthorBadge.waitForExistence(timeout: 5))
            XCTAssertEqual(
                name.frame.midY,
                threadAuthorBadge.frame.midY,
                accuracy: 2,
                "用户名和楼主徽章必须保持在同一行"
            )
        }
    }

    private func assertTrailingLikeControl(
        _ control: XCUIElement,
        fullCount: Int,
        authorID: Int64,
        isMainPost: Bool,
        in app: XCUIApplication
    ) {
        XCTAssertTrue(control.exists)
        let accessibilityValue = control.value as? String ?? ""
        let reportedDigits = accessibilityValue.unicodeScalars
            .filter { CharacterSet.decimalDigits.contains($0) }
            .map(String.init)
            .joined()
        XCTAssertEqual(reportedDigits, "\(fullCount)")
        assertMinimumTapTarget(control)
        XCTAssertLessThan(
            control.frame.height,
            80,
            "即使在 Accessibility XXXL 下，点赞图标和数字也只能占一行"
        )
        XCTAssertGreaterThan(control.frame.midX, app.frame.midX)

        let badge = app.descendants(matching: .any)["thread-user-level-badge-\(authorID)"]
        XCTAssertTrue(badge.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(
            badge.frame.maxX,
            control.frame.minX + 1,
            "左侧用户信息不得覆盖右侧点赞区"
        )
        XCTAssertEqual(
            badge.frame.midY,
            control.frame.midY,
            accuracy: 3,
            "点赞区应在作者行右侧居中且保持单行"
        )

        let nameIdentifier = isMainPost ? "thread-main-user-name" : "thread-user-name-\(authorID)"
        let name = app.descendants(matching: .any)[nameIdentifier]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        if name.frame.maxX.isFinite {
            XCTAssertLessThanOrEqual(name.frame.maxX, control.frame.minX + 1)
        }
    }

    private func appearanceOption(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons
            .matching(identifier: "appearance-picker")
            .matching(NSPredicate(format: "label == %@", title))
            .firstMatch
    }

    private func pickerOption(
        _ title: String,
        identifier: String,
        exactLabel: Bool = true,
        in app: XCUIApplication
    ) -> XCUIElement {
        if identifier != "reading-media-loading-picker" {
            return app.segmentedControls[identifier].buttons[title]
        }
        let labelPredicate = exactLabel
            ? NSPredicate(format: "label == %@", title)
            : NSPredicate(format: "label BEGINSWITH %@", title)
        return app.buttons
            .matching(identifier: identifier)
            .matching(labelPredicate)
            .firstMatch
    }

    private func revealBySwipingUp(
        _ element: XCUIElement,
        in app: XCUIApplication,
        maxSwipes: Int
    ) -> Bool {
        if element.waitForExistence(timeout: 2), element.isHittable {
            return true
        }
        for _ in 0..<maxSwipes {
            app.swipeUp()
            if element.exists, element.isHittable {
                return true
            }
        }
        return element.exists && element.isHittable
    }

    private func threadRows(in app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "thread-row")
    }

    private func scrollToHittable(
        _ element: XCUIElement,
        in scrollView: XCUIElement,
        maxSwipes: Int = 8,
        requireVisibleCenter: Bool = false
    ) -> Bool {
        guard element.waitForExistence(timeout: 2), scrollView.exists else { return false }
        func isReady() -> Bool {
            guard element.isHittable else { return false }
            guard requireVisibleCenter else { return true }
            let frame = element.frame
            return scrollView.frame.insetBy(dx: 0, dy: 44).contains(CGPoint(x: frame.midX, y: frame.midY))
        }
        for _ in 0..<maxSwipes {
            if isReady() { return true }
            // A fling can skip an entire short row. Drag at most a third of
            // the viewport and reverse direction if the row is now above it.
            let target = element.frame
            let movesDown = !target.isEmpty && target.midY < scrollView.frame.midY
            let start = scrollView.coordinate(
                withNormalizedOffset: CGVector(dx: 0.5, dy: movesDown ? 0.34 : 0.66)
            )
            let end = scrollView.coordinate(
                withNormalizedOffset: CGVector(dx: 0.5, dy: movesDown ? 0.66 : 0.34)
            )
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: 650, thenHoldForDuration: 0.2)
        }
        return isReady()
    }

    private func waitForHittable(
        _ element: XCUIElement,
        expected: Bool,
        timeout: TimeInterval
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            let matches = expected
                ? (element.exists && element.isHittable)
                : (!element.exists || !element.isHittable)
            if matches {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < deadline
        return expected
            ? (element.exists && element.isHittable)
            : (!element.exists || !element.isHittable)
    }

    private func dismissFullScreenImageBySingleTap(
        in app: XCUIApplication,
        timeout: TimeInterval = 5
    ) {
        let pager = app.descendants(matching: .any)["full-screen-image-pager"]
        XCTAssertTrue(pager.waitForExistence(timeout: timeout))
        XCTAssertFalse(app.buttons["关闭图片"].exists, "图片详情页不应显示独立关闭按钮")

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.3)).tap()
        XCTAssertTrue(
            pager.waitForNonExistence(timeout: timeout),
            "轻点图片应返回来源页面"
        )
    }

    private func waitForAnyLabel(
        _ labels: [String],
        on element: XCUIElement,
        timeout: TimeInterval
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if element.exists, labels.contains(element.label) {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        } while Date() < deadline
        return element.exists && labels.contains(element.label)
    }

    // XCTest on 27.2 can leave the keyboard visible after a synthetic key tap.
    // On 27.3 an injected newline can leave it over the tab bar instead.
    private func submitFocusedSearch(
        _ field: XCUIElement, in app: XCUIApplication, entering keyword: String = ""
    ) {
        guard #available(iOS 27.3, *) else {
            field.typeText(keyword + "\n")
            return
        }
        if !keyword.isEmpty {
            field.typeText(keyword)
            XCTAssertTrue(waitForValueContaining(keyword, on: field, timeout: 5))
        }
        let searchKey = app.keyboards.firstMatch.descendants(matching: .any).matching(
            NSPredicate(format: "identifier ==[c] 'search' OR label ==[c] 'search' OR label == '搜索'")
        ).firstMatch
        if waitForHittable(searchKey, expected: true, timeout: 3) {
            searchKey.tap()
        } else {
            field.typeText("\n")
        }
    }

    private func openGlobalSearch(in app: XCUIApplication) -> XCUIElement {
        XCTAssertFalse(app.searchFields.firstMatch.exists)
        let searchButton = app.buttons["home-search-button"]
        XCTAssertTrue(searchButton.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForHittable(searchButton, expected: true, timeout: 5))
        searchButton.tap()

        XCTAssertTrue(app.navigationBars["搜索"].waitForExistence(timeout: 8))
        let searchField = app.textFields["search-input"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForHittable(searchField, expected: true, timeout: 5))
        searchField.tap()
        return searchField
    }

    private func openTestForumFromHome(_ app: XCUIApplication) {
        let forumField = enterForumHubFromHome(app)
        forumField.tap()
        forumField.typeText("测试")
        app.buttons["进入贴吧"].tap()
        XCTAssertTrue(app.navigationBars["测试吧"].waitForExistence(timeout: 10))
    }

    private func enterForumHubFromHome(_ app: XCUIApplication) -> XCUIElement {
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 8))
        XCTAssertTrue(threadRows(in: app).firstMatch.waitForExistence(timeout: 30), "启动后首页未完成加载")
        let hub = rootTab("进吧", in: app)
        XCTAssertNotNil(waitForStableFrame(of: hub, consecutiveSamples: 3), "进吧标签尚未完成布局")
        XCTAssertTrue(waitForHittable(hub, expected: true, timeout: 8), "进吧标签不可点击")
        hub.tap()
        let field = app.textFields["输入吧名"]
        XCTAssertTrue(field.waitForExistence(timeout: 12), "点进吧后未进入吧列表")
        return field
    }

    private func openFirstFollowedForum(in app: XCUIApplication) {
        _ = enterForumHubFromHome(app)
        let forumRow = app.buttons.matching(identifier: "forum-hub-forum-row").firstMatch
        XCTAssertTrue(forumRow.waitForExistence(timeout: 12), "已进入进吧页，但未显示关注的吧")
        XCTAssertTrue(waitForHittable(forumRow, expected: true, timeout: 5))
        forumRow.tap()
        XCTAssertTrue(app.navigationBars["测试吧"].waitForExistence(timeout: 8))
    }

    private func rootTabCoordinate(_ label: String, in app: XCUIApplication) -> XCUICoordinate {
        // Capture on the root screen: a pushed screen can have a back button
        // with the same label, and search initially covers the tab with a keyboard.
        let tabFrame = rootTab(label, in: app).frame
        let appFrame = app.frame
        return app.coordinate(withNormalizedOffset: CGVector(
            dx: (tabFrame.midX - appFrame.minX) / appFrame.width,
            dy: (tabFrame.midY - appFrame.minY) / appFrame.height
        ))
    }

    private func rootTab(_ label: String, in app: XCUIApplication) -> XCUIElement {
        let symbolIdentifier: String?
        switch label {
        case "首页": symbolIdentifier = "house"
        case "进吧": symbolIdentifier = "square.grid.2x2"
        case "我的": symbolIdentifier = "person.circle"
        default: symbolIdentifier = nil
        }
        if let symbolIdentifier {
            let symbolButton = app.buttons.matching(identifier: symbolIdentifier).firstMatch
            if symbolButton.exists { return symbolButton }
        }
        let labeledButton = app.buttons.matching(
            NSPredicate(format: "label == %@ OR identifier == %@", label, label)
        ).firstMatch
        if labeledButton.exists { return labeledButton }
        return app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@ OR identifier == %@", label, label))
            .firstMatch
    }

    private func assertLikeCountIsReadOnly(identifier: String, in app: XCUIApplication) {
        let count = app.descendants(matching: .any)[identifier]
        XCTAssertTrue(count.waitForExistence(timeout: 5), "关闭点赞后仍应显示 \(identifier) 的赞数")
        XCTAssertFalse(app.buttons[identifier].exists, "关闭点赞后 \(identifier) 不应仍是按钮")
        XCTAssertTrue(count.label.contains("点赞"), "只读计数仍应提供完整的点赞无障碍标签")
    }

    private func openFirstThread(in app: XCUIApplication) {
        let firstOpenArea = app.descendants(matching: .any).matching(identifier: "thread-open-area").firstMatch
        XCTAssertTrue(firstOpenArea.waitForExistence(timeout: 45))
        firstOpenArea.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        // Don't spend a second polling cycle on an already visible detail.
        // The return-to-top banner is already counting down at this point.
        let more = app.buttons["更多"]
        if more.waitForExistence(timeout: 5) { return }
        if firstOpenArea.exists { firstOpenArea.tap() }
        XCTAssertTrue(more.waitForExistence(timeout: 8))
    }

    private func visibleThreadAuthorButton(in app: XCUIApplication) -> XCUIElement {
        let predicate = NSPredicate(
            format: "identifier == %@ OR identifier BEGINSWITH %@",
            "thread-main-user-button",
            "thread-user-button-"
        )
        let candidates = app.buttons.matching(predicate)
        if candidates.firstMatch.waitForExistence(timeout: 3), candidates.firstMatch.isHittable {
            return candidates.firstMatch
        }
        for _ in 0..<6 {
            app.swipeDown()
            if candidates.firstMatch.exists, candidates.firstMatch.isHittable {
                return candidates.firstMatch
            }
        }
        return candidates.firstMatch
    }

    private func middleSwipeRight(in app: XCUIApplication, y: CGFloat = 0.38) {
        // Let any in-flight navigation transition finish first. UIKit ignores
        // the pop gesture while a transition is running, and call sites decide
        // the next screen has arrived by querying a marker that appears as soon
        // as the incoming view renders — before the transition ends. On a
        // loaded runner the transition outlives that marker, so the swipe lands
        // mid-transition and is dropped with no diagnostic: the gesture is
        // synthesized, the app goes idle, and the route simply never changes.
        // Deliberately not a retry-until-popped loop: several tests assert this
        // gesture pops exactly one level, and a second swipe would break them.
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))

        if #available(iOS 26.0, *) {
            // Coordinate injection does not enter UIKit's content-pop
            // recognizer. XCTest's system swipe event does.
            app.swipeRight()
            return
        }

        if #unavailable(iOS 17.0) {
            // The iOS 16 runtime does not route XCTest touch injection through
            // UIScreenEdgePanGestureRecognizer. A dedicated UI diagnostic test
            // verifies the live SwiftUI navigation stack's recognizer and
            // system delegate; route-depth cases use the native back item.
            let backButton = app.navigationBars.buttons.element(boundBy: 0)
            XCTAssertTrue(backButton.waitForExistence(timeout: 5))
            backButton.tap()
            return
        }

        // Start at the leading pixel. On the 2x SE simulator a drag from
        // 1% (3.75 pt) can miss UIKit's native screen-edge recognizer.
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.001, dy: y))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: y))
        start.press(forDuration: 0.1, thenDragTo: end)
    }

    private func subpostDismissSwipeRight(in app: XCUIApplication, y: CGFloat = 0.38) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: y))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: y))
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    private func visibleThreadInlineImage(
        in app: XCUIApplication,
        searchingTowardTop: Bool = false
    ) -> XCUIElement? {
        let inlineImage = app.descendants(matching: .any)["thread-inline-image"]
        if inlineImage.waitForExistence(timeout: 2), inlineImage.isHittable {
            return inlineImage
        }
        let scrollView = app.scrollViews["thread-detail-scroll-view"]
        for _ in 0..<20 {
            if inlineImage.exists, inlineImage.isHittable {
                return inlineImage
            }
            if searchingTowardTop {
                scrollView.swipeDown()
            } else {
                scrollView.swipeUp()
            }
        }
        return inlineImage.exists && inlineImage.isHittable ? inlineImage : nil
    }

    private func waitForElement(named name: String, in app: XCUIApplication, maxSwipes: Int) -> Bool {
        let element = app.buttons[name]
        if element.waitForExistence(timeout: 5), element.isHittable {
            return true
        }

        for _ in 0..<maxSwipes {
            if element.exists && element.isHittable {
                return true
            }
            app.swipeUp()
        }
        return element.exists && element.isHittable
    }

    private func waitForStaticText(named name: String, in app: XCUIApplication, maxSwipes: Int) -> Bool {
        let element = app.staticTexts[name]
        if element.waitForExistence(timeout: 3) { return true }
        for _ in 0..<maxSwipes {
            if element.exists { return true }
            app.swipeUp()
        }
        return element.exists
    }

    private func waitForLabelContaining(_ text: String, in app: XCUIApplication, maxSwipes: Int) -> Bool {
        let element = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", text))
            .firstMatch
        if element.waitForExistence(timeout: 3) { return true }
        for _ in 0..<maxSwipes {
            if element.exists { return true }
            app.swipeUp()
        }
        return element.exists
    }

    private func buttonLabelContaining(
        _ text: String,
        in app: XCUIApplication,
        maxSwipes: Int
    ) -> XCUIElement? {
        let element = app.buttons
            .matching(NSPredicate(format: "label CONTAINS %@", text))
            .firstMatch
        if element.waitForExistence(timeout: 8), element.isHittable { return element }
        for _ in 0..<maxSwipes {
            if element.exists, element.isHittable { return element }
            app.swipeUp()
        }
        return element.exists && element.isHittable ? element : nil
    }

    private func elementWithIdentifier(
        _ identifier: String,
        in app: XCUIApplication,
        maxSwipes: Int
    ) -> XCUIElement? {
        let element = app.descendants(matching: .any)
            .matching(identifier: identifier)
            .firstMatch
        if element.waitForExistence(timeout: 5) { return element }
        for _ in 0..<maxSwipes {
            app.swipeUp()
            if element.waitForExistence(timeout: 1) { return element }
        }
        return element.exists ? element : nil
    }

    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

@MainActor
extension XCTestCase {
    func assertMinimumTapTarget(
        _ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line
    ) {
        // XCTest can return 43.999992 for a 44 pt frame after a transition.
        let frame = element.frame
        let precision: CGFloat = 0.001
        XCTAssertGreaterThanOrEqual(frame.width + precision, 44, file: file, line: line)
        XCTAssertGreaterThanOrEqual(frame.height + precision, 44, file: file, line: line)
    }

    func assertProfileName(_ name: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let profileName = app.descendants(matching: .any)
            .matching(identifier: "user-profile-name")
            .matching(NSPredicate(format: "value == %@ OR label == %@", name, name))
            .firstMatch
        XCTAssertTrue(profileName.waitForExistence(timeout: 5), "用户主页昵称应为 \(name)", file: file, line: line)
    }
}

#if targetEnvironment(simulator)
// The fixture runner and the host exchange only fixed pose names. No testing
// hooks, files or simulated input are included in the application itself.
extension TiebaPureUITests {
    private enum DuoPose: String { case prepareCover, stay, cover, wide, tall, half, side, flipped, cycle }

    private func requireDuoDriver() throws {
        try XCTSkipUnless(usesDuoDriver, "Run with the manual iPhone Duo workflow.")
        // Establish the display before launch, so an earlier test cannot
        // trigger a full-resolution image load or swap playback controls.
        // The runner handles each request path once, even across tests.
        _ = try requestDuoPose(.prepareCover, "prepare-" + UUID().uuidString.lowercased())
    }

    @discardableResult
    private func duo(_ app: XCUIApplication, _ pose: DuoPose, _ label: String) throws -> CGRect {
        let frame = try requestDuoPose(pose, label)
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), label)
        return frame
    }

    private func requestDuoPose(_ pose: DuoPose, _ label: String) throws -> CGRect {
        let directory = FileManager.default.temporaryDirectory
        let request = directory.appendingPathComponent("tiebapure-duo-" + label + ".pose")
        let response = request.appendingPathExtension("done")
        try? FileManager.default.removeItem(at: response)
        defer {
            try? FileManager.default.removeItem(at: request)
            try? FileManager.default.removeItem(at: response)
        }
        try pose.rawValue.write(to: request, atomically: true, encoding: .utf8)
        let timeLimit = Date().addingTimeInterval(290)
        while Date() < timeLimit {
            if let status = try? String(contentsOf: response, encoding: .utf8) {
                // On the inner display XCTest can keep reporting a portrait
                // app frame while individual controls use landscape coordinates.
                let fields = status.split(separator: " ")
                guard fields.count == 3, fields.first == "ok",
                      let width = Double(fields[1]), let height = Double(fields[2]),
                      width > 0, height > 0 else {
                    return try XCTUnwrap(nil, "Invalid pose response for \(label)")
                }
                return CGRect(x: 0, y: 0, width: width, height: height)
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return try XCTUnwrap(nil, "No simulator response for \(label)")
    }

    func testDuoReaderReflowsWithoutLosingTheSelectedThread() throws {
        try requireDuoDriver()
        let app = launchApp(additionalArguments: ["UITEST_RESET_SAVED_THREADS"], disableAnimations: false)
        try duo(app, .cover, "reader-home")
        openFirstThread(in: app)
        let reader = app.scrollViews["thread-detail-scroll-view"]
        let list = app.descendants(matching: .any).matching(identifier: "thread-open-area").firstMatch
        for (pose, label) in [(DuoPose.stay, "reader-cover"), (.wide, "reader-wide"),
                              (.tall, "reader-tall"), (.half, "reader-half"),
                              (.cover, "reader-return"), (.cycle, "reader-repeated")] {
            let screen = try duo(app, pose, label)
            XCTAssertTrue(reader.waitForExistence(timeout: 12), label)
            for button in [app.buttons["thread-favorite-button"], app.buttons["搜索本吧"], app.buttons["更多"]] {
                XCTAssertTrue(waitForHittable(button.firstMatch, expected: true, timeout: 8), label)
            }
            if pose == .wide {
                XCTAssertTrue(list.waitForExistence(timeout: 8))
                // Scroll containers can span a split view's entire accessibility
                // frame. Compare the visible title in each column instead.
                let title = app.descendants(matching: .any)["thread-main-title"].firstMatch
                let edge = list.frame.maxX
                let frame = try XCTUnwrap(waitForStableFrame(
                    of: title, timeout: 22, consecutiveSamples: 3,
                    matching: { $0.minX >= edge - 1 && $0.width > 0 }
                ))
                XCTAssertLessThan(edge, screen.midX)
                XCTAssertLessThanOrEqual(frame.maxX, screen.maxX + 1)
                XCTAssertTrue(list.isSelected)
                XCTAssertTrue(app.buttons["reader-close-detail"].isHittable)
            }
        }
        app.buttons["更多"].firstMatch.tap()
        XCTAssertTrue(app.buttons["保存到本地"].firstMatch.waitForExistence(timeout: 8))
        try duo(app, .stay, "reader-menu")
    }

    func testDuoExpandedHomeClosesThenRefreshes() throws {
        try requireDuoDriver()
        let app = launchApp(scenario: "refreshUpdate", disableAnimations: false)
        try duo(app, .cover, "reselect-home")
        try duo(app, .wide, "reselect-wide")
        let empty = app.descendants(matching: .any)["split-detail-placeholder"]
        let refreshed = app.buttons["下拉刷新已更新"]
        let reader = app.scrollViews["thread-detail-scroll-view"]
        XCTAssertTrue(empty.waitForExistence(timeout: 8))
        openFirstThread(in: app)
        XCTAssertTrue(reader.waitForExistence(timeout: 8))
        try duo(app, .stay, "reselect-selected")
        try duo(app, .flipped, "reselect-flipped")
        for button in [app.buttons["thread-favorite-button"], app.buttons["搜索本吧"], app.buttons["更多"]] {
            XCTAssertTrue(waitForHittable(button, expected: true, timeout: 8))
        }
        try duo(app, .stay, "reselect-actions")
        let close = app.buttons["reader-close-detail"]
        XCTAssertTrue(close.isHittable)
        close.tap()
        XCTAssertTrue(empty.waitForExistence(timeout: 8))
        openFirstThread(in: app)
        XCTAssertTrue(reader.waitForExistence(timeout: 8))
        let home = rootTab("首页", in: app)
        XCTAssertTrue(home.isHittable)
        home.tap()
        XCTAssertTrue(empty.waitForExistence(timeout: 8))
        XCTAssertFalse(refreshed.waitForExistence(timeout: 2))
        home.tap()
        XCTAssertTrue(refreshed.waitForExistence(timeout: 10))
        XCTAssertTrue(refreshed.isHittable)
        try duo(app, .stay, "reselect-updated")
        try duo(app, .cover, "reselect-return")
        XCTAssertTrue(refreshed.isHittable)
        XCTAssertFalse(reader.exists)
    }

    func testDuoProfileAndSourceKeepTheirNavigationDepth() throws {
        try requireDuoDriver()
        let app = launchApp(disableAnimations: false)
        try duo(app, .cover, "profile-home")
        openFirstThread(in: app)
        let author = app.buttons["thread-main-user-button"]
        XCTAssertTrue(author.waitForExistence(timeout: 8))
        author.tap()
        let profile = app.descendants(matching: .any)["user-profile-screen"]
        XCTAssertTrue(profile.waitForExistence(timeout: 8))
        try duo(app, .wide, "profile-wide")
        XCTAssertTrue(profile.exists)
        try duo(app, .cover, "profile-folded")
        let source = app.buttons["user-profile-thread-row-1001"]
        XCTAssertTrue(scrollToHittable(source, in: app.scrollViews["user-profile-screen"]))
        source.tap()
        XCTAssertTrue(profile.waitForNonExistence(timeout: 8))
        XCTAssertTrue(waitForHittable(author, expected: true, timeout: 8))
        try duo(app, .stay, "profile-reader")
        middleSwipeRight(in: app, y: 0.2)
        XCTAssertTrue(app.scrollViews["thread-detail-scroll-view"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.buttons["home-search-button"].isHittable)
    }

    func testDuoSubpostSheetReturnsToTheSameThread() throws {
        try requireDuoDriver()
        let app = launchApp(scenario: "subpostReference", disableAnimations: false)
        try duo(app, .cover, "subposts-home")
        openFirstThread(in: app)
        XCTAssertTrue(waitForElement(named: "查看全部4条回复", in: app, maxSwipes: 20))
        app.buttons["查看全部4条回复"].tap()
        let sheet = app.navigationBars["2楼的回复(4条)"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 8))
        try duo(app, .wide, "subposts-wide")
        XCTAssertTrue(sheet.exists)
        try duo(app, .half, "subposts-half")
        XCTAssertTrue(sheet.exists)
        try duo(app, .cover, "subposts-return")
        XCTAssertTrue(sheet.exists)
        let author = app.buttons.matching(identifier: "thread-user-button-1").firstMatch
        XCTAssertTrue(author.waitForExistence(timeout: 8))
        author.tap()
        let profile = app.descendants(matching: .any)["user-profile-screen"]
        XCTAssertTrue(profile.waitForExistence(timeout: 8))
        middleSwipeRight(in: app)
        XCTAssertTrue(profile.waitForNonExistence(timeout: 8))
        XCTAssertTrue(sheet.waitForExistence(timeout: 8))
        subpostDismissSwipeRight(in: app)
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.scrollViews["thread-detail-scroll-view"].exists)
    }

    func testDuoMediaDismissalReturnsToTheScrolledThumbnail() throws {
        try requireDuoDriver()
        let app = launchApp(scenario: "imageGesture", disableAnimations: false)
        try duo(app, .cover, "hero-home")
        let media = app.buttons["media-item-image-1004-1"]
        XCTAssertTrue(revealBySwipingUp(media, in: app, maxSwipes: 8))
        XCTAssertFalse(app.buttons["media-item-image-1001-1"].isHittable)
        media.tap()
        let pager = app.descendants(matching: .any)["full-screen-image-pager"]
        XCTAssertTrue(pager.waitForExistence(timeout: 8))
        let screen = try duo(app, .wide, "hero-preview")
        let surface = app.images["full-screen-image-zoom-surface-0"]
        XCTAssertTrue(waitForHittable(surface, expected: true, timeout: 8))
        // After a fold the app coordinate space can still describe the old
        // display. Use the actual page for the tap, including its black margin.
        print("Duo inner image", screen, "app", app.frame, "surface", surface.frame)
        surface.coordinate(withNormalizedOffset: CGVector(dx: 0.20, dy: 0.30)).tap()
        let closed = pager.waitForNonExistence(timeout: 12)
        try duo(app, .stay, closed ? "hero-dismissed" : "hero-tap-failed")
        XCTAssertTrue(closed, "内屏单击图片两侧的空白应返回原列表")
        XCTAssertTrue(waitForHittable(media, expected: true, timeout: 8))
        media.tap()
        XCTAssertTrue(pager.waitForExistence(timeout: 8))
        try duo(app, .cover, "hero-return")
        XCTAssertTrue(waitForHittable(surface, expected: true, timeout: 8))
        surface.tap()
        XCTAssertTrue(pager.waitForNonExistence(timeout: 12))
        XCTAssertTrue(waitForHittable(media, expected: true, timeout: 8))
        try duo(app, .stay, "hero-list-return")
    }

    func testDuoSearchSurvivesTypingAndSubmission() throws {
        try requireDuoDriver()
        let app = launchApp(disableAnimations: false)
        try duo(app, .cover, "search-home")
        let field = openGlobalSearch(in: app)
        field.typeText("pixel")
        try duo(app, .stay, "search-typing")
        try duo(app, .wide, "search-wide")
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertEqual(field.value as? String, "pixel")
        // Tapping an already focused field after unfolding opens the selection menu.
        if !app.keyboards.firstMatch.exists { field.tap() }
        submitFocusedSearch(field, in: app)
        assertFirstSearchRowFollowsControls(in: app)
        try duo(app, .tall, "search-results")
        try duo(app, .cover, "search-return")
        XCTAssertEqual(field.value as? String, "pixel")
        assertFirstSearchRowFollowsControls(in: app)
    }

    private func openReplyEditor(in app: XCUIApplication) -> XCUIElement {
        openFirstThread(in: app)
        let action = app.buttons["thread-compose-reply-button"]
        XCTAssertTrue(action.waitForExistence(timeout: 10))
        action.tap()
        let confirm = app.alerts["实验性发布功能"].buttons["了解并继续"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        confirm.tap()
        let editor = app.textViews["正文内容"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        return editor
    }

    private func beginMultilineReply(in app: XCUIApplication) -> XCUIElement {
        let editor = openReplyEditor(in: app)
        // An arrow-key event can be ignored on a software keyboard. Tap the
        // empty first line to place the caret before a known suffix instead.
        editor.typeText("\n1234")
        editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 12, dy: 9)).tap()
        editor.typeText("56")
        XCTAssertEqual(editor.value as? String, "56\n1234")
        return editor
    }

    private func assertReplyVisible(_ editor: XCUIElement, in app: XCUIApplication, minimumHeight: CGFloat = 44) {
        // An obscured text view may still be hittable through a thin strip.
        // A full line must fit above the keyboard accessory bar.
        let input = editor.frame
        let controls = app.buttons["表情"]
        XCTAssertTrue(controls.isHittable)
        guard !input.isEmpty, input.minY.isFinite, editor.isHittable else {
            return XCTFail("键盘弹出后正文不可见")
        }
        let bar = controls.frame
        let beside = bar.minX >= input.maxX || bar.maxX <= input.minX
        let visibleBottom = beside ? input.maxY : min(input.maxY, bar.minY - 6)
        let visibleTop = max(input.minY, app.navigationBars.firstMatch.frame.maxY)
        XCTAssertGreaterThanOrEqual(visibleBottom - visibleTop, minimumHeight)
    }

    func testReplyActionsFitAboveKeyboardAtLargestTextSize() {
        let app = launchApp(account: "loggedIn", additionalArguments: [
            "UITEST_RESET_CONTENT_SUBMISSION",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        ], disableAnimations: false)
        let editor = openReplyEditor(in: app)
        editor.typeText("中文")
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        guard waitForStableFrame(of: app, matching: { $0.width > $0.height }) != nil else {
            return XCTFail("大字号回复编辑器没有完成横屏布局")
        }
        let controls = ["图片", "表情", "保存草稿"].map { app.buttons[$0].firstMatch }
        // The largest body style needs about 64 points for one line.
        assertReplyVisible(editor, in: app, minimumHeight: 64)
        for control in controls {
            XCTAssertTrue(control.isHittable)
            assertMinimumTapTarget(control)
        }
        for (left, right) in zip(controls, controls.dropFirst()) {
            XCTAssertFalse(left.frame.intersects(right.frame))
            XCTAssertEqual(left.frame.midY, right.frame.midY, accuracy: 2)
        }
        attachScreenshot(named: "fixture-landscape-reply-large")
        controls[1].tap()
        let close = app.buttons["收起表情"]
        let face = app.buttons["content-composer-emoticon-image_emoticon1"]
        // With Reduce Motion the panel appears before UIKit finishes
        // withdrawing its keyboard from the accessibility hierarchy.
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(waitForHittable(close, expected: true, timeout: 8))
        XCTAssertTrue(waitForHittable(face, expected: true, timeout: 8))
        XCTAssertEqual(editor.value as? String, "中文")
        face.tap()
        XCTAssertTrue(waitForValueContaining("中文 #(呵呵)", on: editor, timeout: 5))
        let input = editor.frame
        let panelTop = min(close.frame.minY, face.frame.minY) - 8
        XCTAssertGreaterThanOrEqual(min(input.maxY, panelTop) - input.minY, 64)
        attachScreenshot(named: "fixture-landscape-emoticons-large")
    }

    func testLandscapeReplyRemainsVisibleAboveKeyboard() {
        let app = launchApp(account: "loggedIn",
                            additionalArguments: ["UITEST_RESET_CONTENT_SUBMISSION"],
                            disableAnimations: false)
        let editor = beginMultilineReply(in: app)
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        guard waitForStableFrame(of: app, matching: { $0.width > $0.height }) != nil else {
            return XCTFail("回复编辑器没有完成横屏布局")
        }
        XCTAssertEqual(editor.value as? String, "56\n1234")
        assertReplyVisible(editor, in: app)
        editor.typeText("7")
        XCTAssertEqual(editor.value as? String, "567\n1234")
        attachScreenshot(named: "fixture-landscape-reply")
    }

    func testDuoUnsentReplySurvivesResizing() throws {
        try requireDuoDriver()
        let app = launchApp(account: "loggedIn",
                            additionalArguments: ["UITEST_RESET_CONTENT_SUBMISSION"],
                            disableAnimations: false)
        try duo(app, .cover, "reply-home")
        let editor = beginMultilineReply(in: app)
        let draft = "56\n1234"
        for (pose, label) in [(DuoPose.stay, "reply-typing"), (.wide, "reply-wide"),
                              (.tall, "reply-tall"), (.cover, "reply-return")] {
            try duo(app, pose, label)
            XCTAssertTrue(editor.waitForExistence(timeout: 8))
            XCTAssertEqual(editor.value as? String, draft)
            assertReplyVisible(editor, in: app)
        }
        // Do not tap the editor. Both focus and the insertion point must survive.
        editor.typeText("7")
        let continued = "567\n1234"
        XCTAssertEqual(editor.value as? String, continued)
        try duo(app, .stay, "reply-continued")

        app.buttons["表情"].tap()
        let close = app.buttons["收起表情"]
        XCTAssertTrue(close.waitForExistence(timeout: 6))
        try duo(app, .wide, "reply-emoticons")
        XCTAssertTrue(waitForHittable(close, expected: true, timeout: 5))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        XCTAssertEqual(editor.value as? String, continued)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
    }

    func testDuoDarkTabsAndForumInput() throws {
        try requireDuoDriver()
        let app = launchApp(additionalArguments: [
            "UITEST_SEED_SCROLLABLE_RECENT_FORUMS",
            "-dev.infinityf4p.tiebapure.appearance", "dark"
        ], resetAppearance: false, disableAnimations: false)
        try duo(app, .cover, "tabs-cover")
        rootTab("进吧", in: app).tap()
        let field = app.textFields["输入吧名"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("test")
        try duo(app, .wide, "tabs-forums")
        XCTAssertEqual(field.value as? String, "test")
        let dismiss = app.buttons["forum-input-dismiss-keyboard"]
        if app.keyboards.firstMatch.exists || dismiss.exists {
            XCTAssertTrue(dismiss.isHittable)
            dismiss.tap()
        }
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 6))
        XCTAssertEqual(field.value as? String, "test")
        try duo(app, .stay, "tabs-ready")
        let manage = app.buttons["forum-hub-recent-manage"]
        XCTAssertTrue(manage.waitForExistence(timeout: 8))
        assertMinimumTapTarget(manage)
        manage.tap()
        let remove = app.buttons.matching(identifier: "forum-hub-recent-delete").firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 8))
        let deleting = remove.label
        try duo(app, .tall, "tabs-manage")
        XCTAssertEqual(remove.label, deleting)
        assertMinimumTapTarget(remove)
        XCTAssertEqual(field.value as? String, "test")
        let done = app.buttons["forum-hub-recent-manage-done"]
        XCTAssertTrue(done.isHittable)
        done.tap()
        XCTAssertTrue(manage.waitForExistence(timeout: 6))
        XCTAssertTrue(remove.waitForNonExistence(timeout: 6))
        let me = rootTab("我的", in: app)
        XCTAssertTrue(waitForHittable(me, expected: true, timeout: 8))
        me.tap()
        XCTAssertTrue(app.buttons["登录百度账号"].waitForExistence(timeout: 10))
        try duo(app, .stay, "tabs-me")
        try duo(app, .side, "tabs-side")
        let home = rootTab("首页", in: app)
        XCTAssertTrue(home.isHittable)
        home.tap()
        try duo(app, .cover, "tabs-return")
        XCTAssertTrue(app.buttons["home-search-button"].isHittable)
    }

    func testDuoMovieKeepsPauseAndCloseAvailable() throws {
        try requireDuoDriver()
        let app = try startFixtureMovie("wide")
        pauseFixture(app)
        let player = app.descendants(matching: .any)["full-screen-video-player"]
        let play = pausedMovieButton(in: app)
        for (pose, label) in [(DuoPose.cover, "movie-cover"), (.wide, "movie-wide"),
                              (.tall, "movie-tall"), (.cover, "movie-return")] {
            let screen = try duo(app, pose, label)
            XCTAssertTrue(player.waitForExistence(timeout: 8))
            XCTAssertTrue(waitForHittable(play, expected: true, timeout: 5), label)
            if #available(iOS 17, *) {
                XCTAssertTrue(movieState("paused", player: player), "开合时应保留用户暂停状态 " + label)
            }
            XCTAssertTrue(screen.contains(play.frame))
        }
        let close = playerButton(["Close", "关闭", "完成"], in: app)
        XCTAssertTrue(close.isHittable)
        close.tap()
        XCTAssertTrue(player.waitForNonExistence(timeout: 8))
    }

    func testDuoExpandsTheVisiblePreviewOnlyWhenItNeedsMorePixels() throws {
        try requireDuoDriver()
        let app = launchApp(additionalArguments: ["UITEST_IMAGE_VIEWER", "UITEST_IMAGE_VIEWER_VIEWPORT_PREVIEW"],
                            disableAnimations: false)
        let button = app.buttons["view-original-image"]
        try duo(app, .cover, "resolution-cover")
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        XCTAssertTrue(button.label.contains("查看原图"))
        try duo(app, .wide, "resolution-open")
        let loaded = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "原图已加载"), object: button
        )
        XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 8), .completed)
        try duo(app, .cover, "resolution-return")
        XCTAssertEqual(button.label, "原图已加载")
    }

    func testDuoImageZoomAndPagingThroughFold() throws {
        try requireDuoDriver()
        let app = launchApp(additionalArguments: ["UITEST_IMAGE_VIEWER", "UITEST_IMAGE_VIEWER_MULTIPLE"],
                            disableAnimations: false)
        try duo(app, .cover, "image-cover")
        let page = app.images["full-screen-image-zoom-surface-0"]
        XCTAssertTrue(page.waitForExistence(timeout: 8))
        page.doubleTap()
        try duo(app, .stay, "image-zoom")
        try duo(app, .wide, "image-wide")
        XCTAssertTrue(page.isHittable)
        page.swipeLeft()
        let next = app.images["full-screen-image-zoom-surface-1"]
        XCTAssertTrue(next.waitForExistence(timeout: 8))
        try duo(app, .tall, "image-second")
        try duo(app, .cover, "image-closed")
        XCTAssertEqual(app.staticTexts["image-page-indicator"].label, "第2张，共2张")
        next.tap()
        XCTAssertTrue(app.staticTexts["图片来源页"].waitForExistence(timeout: 8))
    }

    func testDuoAccessibleReaderAndLogin() throws {
        try requireDuoDriver()
        let app = launchApp(additionalArguments: ["UITEST_LOGIN_REDIRECT_FIXTURE",
                            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"],
                            disableAnimations: false)
        try duo(app, .cover, "large-cover")
        try duo(app, .wide, "large-wide")
        XCTAssertFalse(app.descendants(matching: .any)["split-detail-placeholder"].exists)
        try duo(app, .cover, "large-return")
        rootTab("我的", in: app).tap()
        let login = app.buttons["登录百度账号"]
        XCTAssertTrue(login.waitForExistence(timeout: 8))
        login.tap()
        let account = app.segmentedControls.buttons["账号登录"]
        XCTAssertTrue(account.waitForExistence(timeout: 8))
        XCTAssertTrue(account.isSelected)
        let skip = app.links["跳过设置密码"]
        XCTAssertTrue(skip.waitForExistence(timeout: 22))
        try duo(app, .stay, "large-account")
        if !skip.isHittable {
            app.webViews.firstMatch.swipeUp()
            try duo(app, .stay, "large-account-scrolled")
        }
        XCTAssertTrue(app.segmentedControls.buttons["扫码登录"].isHittable)
        app.segmentedControls.buttons["扫码登录"].tap()
        let qr = app.buttons["模拟扫码确认"]
        XCTAssertTrue(qr.waitForExistence(timeout: 12))
        try duo(app, .stay, "large-qr")
        assertScanTargetIsVisible(qr, in: app)
        try duo(app, .wide, "large-qr-wide")
        assertScanTargetIsVisible(qr, in: app)
        try duo(app, .cover, "large-qr-return")
        assertScanTargetIsVisible(qr, in: app)
    }
}
#endif

extension TiebaPureUITests {
    func testDuplicateRecommendationPageAutomaticallyAdvances() {
        let app = launchApp(scenario: "duplicateHomePage")
        let first = app.buttons["确定性主帖：回复筛选与媒体布局"]
        XCTAssertTrue(first.waitForExistence(timeout: 16))
        let next = app.buttons["单张超宽图片布局"]
        XCTAssertTrue(next.waitForExistence(timeout: 7), "第二页全部重复时应自动翻到第三页")
    }
}

extension TiebaPureUITests {
    func testDraftPreviewAndConfirmationReflectANewSaveOnReturn() throws {
        let app = launchApp(
            account: "loggedIn",
            additionalArguments: ["UITEST_RESET_CONTENT_SUBMISSION"]
        )
        let previous = "第一版"
        let addition = "最新内容"
        let title = app.textFields["帖子标题"]
        let editor = app.textViews["正文内容"]
        let forum = app.navigationBars["测试吧"]
        let entry = app.buttons["my-drafts-entry"]
        let draft = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'my-draft-' AND NOT (identifier BEGINSWITH 'my-draft-delete-')")
        ).firstMatch
        func closeAndSave() {
            app.navigationBars["发布新帖"].buttons["取消"].tap()
            let save = app.buttons["保存草稿并关闭"].firstMatch
            XCTAssertTrue(save.waitForExistence(timeout: 6))
            save.tap()
            XCTAssertTrue(forum.waitForExistence(timeout: 8))
        }
        func goBack() {
            let back = app.navigationBars.buttons.firstMatch
            XCTAssertTrue(back.waitForExistence(timeout: 6))
            back.tap()
        }

        _ = beginNewThreadInFollowedForum(app)
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        title.tap()
        title.typeText("草稿校验")
        XCTAssertEqual(title.value as? String, "草稿校验")
        editor.tap()
        editor.typeText(previous)
        XCTAssertEqual(editor.value as? String, previous)
        closeAndSave()
        goBack()
        rootTab("我的", in: app).tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()
        XCTAssertTrue(draft.waitForExistence(timeout: 8))
        XCTAssertTrue(draft.label.contains(previous), "first list: \(draft.label)")
        draft.tap()
        let compose = app.buttons["forum-new-thread-button"]
        XCTAssertTrue(compose.waitForExistence(timeout: 8))
        compose.tap()
        XCTAssertTrue(waitForValueContaining(previous, on: editor, timeout: 7))
        editor.tap()
        editor.typeText(addition)
        XCTAssertTrue(waitForValueContaining(addition, on: editor, timeout: 6), "Edited draft: \(editor.value ?? "")")
        closeAndSave()
        goBack()
        XCTAssertTrue(draft.waitForExistence(timeout: 8))
        let updated = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@", addition),
            object: draft
        )
        XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 5), .completed)
        let trash = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'my-draft-delete-'")).firstMatch
        XCTAssertTrue(trash.waitForExistence(timeout: 5))
        trash.tap()
        let message = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", addition)).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        let delete = app.buttons["删除草稿"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        XCTAssertTrue(app.staticTexts["本机没有草稿"].firstMatch.waitForExistence(timeout: 6))
    }
}

extension TiebaPureUITests {
    private func openOwnReplies(_ scenario: String, id: String = "2002") -> XCUIApplication {
        let app = launchApp(scenario: scenario, account: "loggedIn")
        rootTab("我的", in: app).tap()
        let entry = app.buttons["my-replies-entry"]
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        entry.tap()
        XCTAssertTrue(app.buttons["my-reply-\(id)"].waitForExistence(timeout: 8))
        return app
    }

    private func confirmFixtureReplyDeletion(in app: XCUIApplication) {
        app.buttons["my-reply-delete-2002"].tap()
        let confirm = app.buttons["删除回复"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 6))
        confirm.tap()
    }

    func testOwnReplyOpensItsFloor() {
        let app = openOwnReplies("ownReplies")
        app.buttons["my-reply-2002"].tap()
        XCTAssertTrue(waitForLabelContaining("已定位搜索命中回复", in: app, maxSwipes: 3))
        XCTAssertFalse(app.buttons["thread-subpost-done"].exists)
    }

    func testOwnNestedReplyScrollsToTargetOnSecondPageWithoutSwiping() {
        let app = openOwnReplies("unnumberedSubposts", id: "3965")
        app.buttons["my-reply-3965"].tap()
        let done = app.buttons["thread-subpost-done"]
        XCTAssertTrue(waitForHittable(done, expected: true, timeout: 10))
        let reply = app.buttons["thread-subpost-like-button-3965"]
        XCTAssertTrue(waitForHittable(reply, expected: true, timeout: 10))
        attachScreenshot(named: "fixture-own-reply-second-page-target")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 6))
    }

    func testOwnRepliesRetryKeepsFirstPageAndAdvancesPastDuplicates() {
        let app = openOwnReplies("replyPageFailure")
        app.buttons["my-replies-load-more"].tap()
        let retry = app.buttons["重试"].firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["my-reply-2002"].exists)
        attachScreenshot(named: "fixture-own-reply-read-retry")
        retry.tap()
        XCTAssertTrue(app.buttons["my-reply-2103"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["my-reply-2002"].exists)
        XCTAssertFalse(app.buttons["my-replies-load-more"].exists)
    }

    func testOwnReplyDeletionAsksForConfirmationAndHidesStaleRows() {
        let app = openOwnReplies("ownReplies")
        app.buttons["my-reply-delete-2002"].tap()
        let dialog = app.sheets.firstMatch
        XCTAssertTrue(dialog.waitForExistence(timeout: 5))
        XCTAssertTrue(dialog.buttons["删除回复"].exists)
        if dialog.buttons["取消"].exists {
            dialog.buttons["取消"].tap()
        } else {
            // iOS 27 may present this as a popover without a cancel row.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.55)).tap()
        }
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5))
        XCTAssertTrue(waitForHittable(app.buttons["my-reply-delete-2002"], expected: true, timeout: 5))
        confirmFixtureReplyDeletion(in: app)
        let empty = app.descendants(matching: .any)["my-replies-empty"]
        XCTAssertTrue(empty.waitForExistence(timeout: 6))
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["my-replies-entry"].tap()
        XCTAssertTrue(empty.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["my-reply-2002"].exists)
    }

    func testUnconfirmedReplyDeletionOnlyOffersAReadUntilChecked() {
        let app = openOwnReplies("replyDeletionUnknown")
        confirmFixtureReplyDeletion(in: app)
        let alert = app.alerts["删除结果待确认"]
        XCTAssertTrue(alert.waitForExistence(timeout: 6))
        XCTAssertTrue(alert.buttons["刷新核对"].exists)
        alert.buttons["好"].tap()
        let check = app.buttons["my-reply-check-2002"]
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["my-reply-delete-2002"].exists)
        check.tap()
        XCTAssertTrue(app.buttons["my-reply-delete-2002"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["my-reply-2002"].exists)
    }

    func testPendingReplyCannotBeDeletedAgainAfterReopeningList() {
        let app = openOwnReplies("slowReplyDeletion")
        confirmFixtureReplyDeletion(in: app)
        XCTAssertTrue(app.buttons["my-reply-delete-2002"].waitForNonExistence(timeout: 6))
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["my-replies-entry"].tap()
        let row = app.buttons["my-reply-2002"]
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        XCTAssertFalse(row.isEnabled)
        XCTAssertFalse(app.buttons["my-reply-delete-2002"].exists)
    }
}
