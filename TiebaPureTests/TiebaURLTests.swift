import JavaScriptCore
import XCTest
@testable import TiebaPure

final class TiebaURLTests: XCTestCase {
    func testTiebaURLUpgradesHTTPImageURLToHTTPS() {
        let url = TiebaURL.make("http://tiebapic.baidu.com/forum/pic/item/a.jpg?tbpicau=test")

        XCTAssertEqual(url?.absoluteString, "https://tiebapic.baidu.com/forum/pic/item/a.jpg?tbpicau=test")
    }

    func testTiebaURLHandlesProtocolRelativeURL() {
        let url = TiebaURL.make("//tb.himg.baidu.com/sys/portrait/item/user")

        XCTAssertEqual(url?.absoluteString, "https://tb.himg.baidu.com/sys/portrait/item/user")
    }

    func testTiebaURLRejectsDangerousSchemesUserInfoAndLocalTargets() {
        XCTAssertNil(TiebaURL.webpage("javascript:alert(1)"))
        XCTAssertNil(TiebaURL.image("file:///tmp/private"))
        XCTAssertNil(TiebaURL.video("data:video/mp4;base64,AAAA"))
        XCTAssertNil(TiebaURL.webpage("https://user:pass@example.com/path"))
        XCTAssertNil(TiebaURL.webpage("https://localhost/path"))
        XCTAssertNil(TiebaURL.webpage("https://127.0.0.1/path"))
        XCTAssertNil(TiebaURL.webpage("https://10.0.0.8/path"))
        XCTAssertNil(TiebaURL.webpage("https://172.20.0.1/path"))
        XCTAssertNil(TiebaURL.webpage("https://192.168.1.1/path"))
        XCTAssertNil(TiebaURL.webpage("https://[::1]/path"))
        XCTAssertNil(TiebaURL.webpage("https://2130706433/path"))
        XCTAssertNil(TiebaURL.webpage("https://0x7f000001/path"))
        XCTAssertNil(TiebaURL.webpage("https://0177.0.0.1/path"))
        XCTAssertNil(TiebaURL.webpage("https://127.1/path"))
        XCTAssertNil(TiebaURL.webpage("https://localhost./path"))
        XCTAssertNil(TiebaURL.webpage("https://printer.local/path"))
        XCTAssertNil(TiebaURL.webpage("https://[0:0:0:0:0:0:0:1]/path"))
        XCTAssertNil(TiebaURL.webpage("https://[::ffff:127.0.0.1]/path"))
        XCTAssertNil(TiebaURL.webpage("https://[fc00::1]/path"))
        XCTAssertNil(TiebaURL.webpage("https://[fe80::1]/path"))
        XCTAssertNil(TiebaURL.webpage("http://user:pass@example.com/path"))
        XCTAssertNil(TiebaURL.webpage("http://localhost/path"))
        XCTAssertNil(TiebaURL.webpage("http://127.0.0.1/path"))
        XCTAssertNil(TiebaURL.webpage("http://192.168.1.1/path"))
    }

    func testTiebaURLAcceptsOnlyPublicHTTPSAndUpgradesHTTP() {
        XCTAssertEqual(TiebaURL.webpage("https://tieba.baidu.com/p/1")?.scheme, "https")
        XCTAssertEqual(TiebaURL.image("http://tiebapic.baidu.com/a.jpg")?.absoluteString, "https://tiebapic.baidu.com/a.jpg")
    }

    func testVideoPresentationRevalidatesInitialURLs() throws {
        let secureVideo = try XCTUnwrap(URL(string: "https://tb-video.bdstatic.com/demo.mp4"))
        let insecureVideo = try XCTUnwrap(URL(string: "http://tb-video.bdstatic.com/demo.mp4"))
        let privateWebpage = try XCTUnwrap(URL(string: "https://127.0.0.1/watch"))

        XCTAssertEqual(TiebaVideoSourcePolicy.videoURL(secureVideo), secureVideo)
        XCTAssertEqual(TiebaVideoSourcePolicy.videoURL(insecureVideo), secureVideo)
        XCTAssertNil(TiebaVideoSourcePolicy.videoURL(URL(fileURLWithPath: "/tmp/private.mp4")))
        XCTAssertNil(TiebaVideoSourcePolicy.videoURL(URL(string: "https://video.example/demo.mp4")))
        XCTAssertNil(TiebaVideoSourcePolicy.videoURL(URL(
            string: "https://tb-video.bdstatic.com.attacker.example/demo.mp4"
        )))
        XCTAssertNil(TiebaVideoSourcePolicy.videoURL(URL(
            string: "https://tb-video.bdstatic.com/demo.m3u8"
        )))
#if DEBUG
        let fixtureVideo = try XCTUnwrap(URL(
            string: "https://fixture-success.invalid/media-policy-video.mp4"
        ))
        XCTAssertEqual(TiebaVideoSourcePolicy.videoURL(fixtureVideo), fixtureVideo)
#endif
        XCTAssertNil(TiebaVideoSourcePolicy.webpageURL(privateWebpage))
    }

    func testRedirectPolicyRevalidatesEveryDestination() {
        XCTAssertTrue(SecureRemoteRedirectScope.publicHTTPS.allows(URL(string: "https://tiebapic.baidu.com/a.jpg")))
        XCTAssertFalse(SecureRemoteRedirectScope.publicHTTPS.allows(URL(string: "http://tiebapic.baidu.com/a.jpg")))
        XCTAssertFalse(SecureRemoteRedirectScope.publicHTTPS.allows(URL(string: "https://2130706433/private")))
        XCTAssertFalse(SecureRemoteRedirectScope.publicHTTPS.allows(URL(string: "https://[::ffff:127.0.0.1]/private")))
        XCTAssertTrue(SecureRemoteRedirectScope.tiebaMediaHTTPS.allows(URL(
            string: "https://tiebapic.baidu.com/forum/pic/item/a.jpg"
        )))
        XCTAssertFalse(SecureRemoteRedirectScope.tiebaMediaHTTPS.allows(URL(
            string: "https://image.example/a.jpg"
        )))
        XCTAssertTrue(SecureRemoteRedirectScope.tiebaVideoHTTPS.allows(URL(
            string: "https://tb-video.bdstatic.com/tieba-smallvideo/demo.mp4"
        )))
        XCTAssertFalse(SecureRemoteRedirectScope.tiebaVideoHTTPS.allows(URL(
            string: "https://tb-video.bdstatic.com/tieba-smallvideo/demo.m3u8"
        )))
        XCTAssertFalse(SecureRemoteRedirectScope.tiebaVideoHTTPS.allows(URL(
            string: "https://video.example/demo.mp4"
        )))
    }

    func testAPIRedirectPolicyNeverForwardsSensitiveRequestsOutsideBaidu() {
        XCTAssertTrue(SecureRemoteRedirectScope.baiduHTTPS.allows(URL(string: "https://c.tieba.baidu.com/c/f/frs/page")))
        XCTAssertFalse(SecureRemoteRedirectScope.baiduHTTPS.allows(URL(string: "https://attacker.example/collect")))
        XCTAssertFalse(SecureRemoteRedirectScope.baiduHTTPS.allows(URL(string: "https://baidu.com.attacker.example/collect")))
    }

    func testMutationRedirectPolicyNeverReplaysPost() {
        let destination = URL(string: "https://tiebac.baidu.com/c/c/post/add?cmd=309731")
        XCTAssertFalse(SecureRemoteRedirectPolicy.allows(
            originalMethod: "POST",
            destination: destination,
            scope: .baiduHTTPS
        ))
        XCTAssertFalse(SecureRemoteRedirectPolicy.allows(
            originalMethod: "PATCH",
            destination: destination,
            scope: .baiduHTTPS
        ))
        XCTAssertTrue(SecureRemoteRedirectPolicy.allows(
            originalMethod: "GET",
            destination: destination,
            scope: .baiduHTTPS
        ))
    }

    func testEmoticonRedirectPolicyAllowsOnlyExactCDNAndValidArtworkPath() {
        XCTAssertTrue(SecureRemoteRedirectScope.bdStaticHTTPS.allows(URL(
            string: "https://tb2.bdstatic.com/tb/editor/images/client/image_emoticon125.png"
        )))
        XCTAssertFalse(SecureRemoteRedirectScope.bdStaticHTTPS.allows(URL(
            string: "https://tb1.bdstatic.com/tb/editor/images/client/image_emoticon125.png"
        )))
        XCTAssertFalse(SecureRemoteRedirectScope.bdStaticHTTPS.allows(URL(
            string: "https://bdstatic.com/tb/editor/images/client/image_emoticon125.png"
        )))
        XCTAssertFalse(SecureRemoteRedirectScope.bdStaticHTTPS.allows(URL(
            string: "https://tb2.bdstatic.com/tb/editor/images/client/not-an-emoticon.png"
        )))
        XCTAssertFalse(SecureRemoteRedirectScope.bdStaticHTTPS.allows(URL(
            string: "https://tb2.bdstatic.com/tb/editor/images/client/image_emoticon1000.png"
        )))
        XCTAssertFalse(SecureRemoteRedirectScope.bdStaticHTTPS.allows(URL(
            string: "https://tb2.bdstatic.com/tb/editor/images/client/nested/image_emoticon1.png"
        )))
        XCTAssertFalse(SecureRemoteRedirectScope.bdStaticHTTPS.allows(URL(
            string: "http://tb2.bdstatic.com/tb/editor/images/client/image_emoticon1.png"
        )))
    }

    func testExternalRouteParsesCustomSchemeAndWebLinks() throws {
        XCTAssertEqual(
            ExternalRoute.parse(try XCTUnwrap(URL(string: "tiebapure://thread/8888888888"))),
            .thread(id: 8_888_888_888, postID: nil)
        )
        XCTAssertEqual(
            ExternalRoute.parse(try XCTUnwrap(URL(string: "tiebapure://thread/123?pid=456"))),
            .thread(id: 123, postID: 456)
        )
        XCTAssertEqual(
            ExternalRoute.parse(try XCTUnwrap(URL(string: "tiebapure://forum/%E5%AD%99%E7%AC%91%E5%B7%9D"))),
            .forum(name: "孙笑川")
        )
        XCTAssertEqual(
            ExternalRoute.parse(try XCTUnwrap(URL(string: "tiebapure://forum?kw=steam"))),
            .forum(name: "steam")
        )
        XCTAssertEqual(
            ExternalRoute.parse(try XCTUnwrap(URL(
                string: "tiebapure://open?url=https%3A%2F%2Ftieba.baidu.com%2Fp%2F9999%3Fpid%3D77"
            ))),
            .thread(id: 9_999, postID: 77)
        )
        XCTAssertEqual(
            ExternalRoute.parse(try XCTUnwrap(URL(string: "https://tieba.baidu.com/p/424242"))),
            .thread(id: 424_242, postID: nil)
        )
        XCTAssertEqual(
            ExternalRoute.parse(try XCTUnwrap(URL(string: "https://tieba.baidu.com/f?kw=%E6%B5%8B%E8%AF%95"))),
            .forum(name: "测试")
        )
        XCTAssertEqual(
            ExternalRoute.parse(try XCTUnwrap(URL(string: "https://tieba.baidu.com/f?kw=%E6%B5%8B%E8%AF%95%E5%90%A7"))),
            .forum(name: "测试吧")
        )
        XCTAssertEqual(
            ExternalRoute.parse(try XCTUnwrap(URL(string: "https://c.tieba.baidu.com/p/31337"))),
            .thread(id: 31_337, postID: nil)
        )
        XCTAssertEqual(
            ExternalRoute.parse(try XCTUnwrap(URL(
                string: "https://tieba.baidu.com/p/123?pid=9223372036854775807"
            ))),
            .thread(id: 123, postID: UInt64(Int64.max))
        )
        XCTAssertEqual(
            ExternalRoute.parse(try XCTUnwrap(URL(
                string: "https://tieba.baidu.com/p/123?pid=9223372036854775808"
            ))),
            .thread(id: 123, postID: nil)
        )
        XCTAssertEqual(
            ExternalRoute.parse(try XCTUnwrap(URL(
                string: "tiebapure://thread/123?post_id=18446744073709551615"
            ))),
            .thread(id: 123, postID: nil)
        )

        XCTAssertNil(ExternalRoute.parse(try XCTUnwrap(URL(string: "tiebapure://thread/abc"))))
        XCTAssertNil(ExternalRoute.parse(try XCTUnwrap(URL(string: "tiebapure://thread/0"))))
        XCTAssertNil(ExternalRoute.parse(try XCTUnwrap(URL(string: "tiebapure://forum/%20"))))
        XCTAssertNil(ExternalRoute.parse(try XCTUnwrap(URL(
            string: "tiebapure://forum/\(String(repeating: "a", count: 101))"
        ))))
        XCTAssertNil(ExternalRoute.parse(try XCTUnwrap(URL(string: "tiebapure://user:pass@thread/123"))))
        XCTAssertNil(ExternalRoute.parse(try XCTUnwrap(URL(string: "https://attacker.example/p/1"))))
        XCTAssertNil(ExternalRoute.parse(try XCTUnwrap(URL(string: "http://tieba.baidu.com/p/1"))))
        XCTAssertNil(ExternalRoute.parse(try XCTUnwrap(URL(string: "https://user:pass@tieba.baidu.com/p/1"))))
        XCTAssertNil(ExternalRoute.parse(try XCTUnwrap(URL(
            string: "tiebapure://open?url=https%3A%2F%2Fattacker.example%2Fp%2F1"
        ))))
        XCTAssertNil(ExternalRoute.parse(try XCTUnwrap(URL(
            string: "tiebapure://open?url=http%3A%2F%2Ftieba.baidu.com%2Fp%2F1"
        ))))
        XCTAssertNil(ExternalRoute.parse(try XCTUnwrap(URL(
            string: "tiebapure://open?url=https%3A%2F%2Fuser%3Apass%40tieba.baidu.com%2Fp%2F1"
        ))))
        XCTAssertNil(ExternalRoute.parse(try XCTUnwrap(URL(string: "https://faketieba.baidu.com.evil.example/p/1"))))
    }

    func testReaderLinkPreservesCanonicalNameAndPostTarget() throws {
        func link(_ string: String) throws -> ReaderLink? { ReaderLink(try XCTUnwrap(URL(string: string))) }
        XCTAssertEqual(try link("https://tieba.baidu.com/f?kw=%E7%BD%91%E5%90%A7"), .tieba(.forum(name: "网吧")))
        XCTAssertEqual(try link("https://tieba.baidu.com/p/42?post_id=16"), .tieba(.thread(id: 42, postID: 16)))
        XCTAssertEqual(try link("https://tieba.baidu.com/p/42?pid=1&post_id=2"), .tieba(.thread(id: 42, postID: nil)))
        for value in [
            "https://tieba.baidu.com.example/p/42", "https://tieba.baidu.com:444/p/42",
            "https://tieba.baidu.com/p/42/extra", "https://tieba.baidu.com/f?kw=a&kw=b",
            "https://tieba.baidu.com/f?kw=%2Ffoo", "https://example.org/article"
        ] {
            let url = try XCTUnwrap(URL(string: value))
            XCTAssertEqual(ReaderLink(url), .website(url))
        }
        XCTAssertNil(try link("tiebapure://thread/42"))
        XCTAssertNil(try link("file:///tmp/thread"))
        XCTAssertNil(try link("https://127.0.0.1/p/42"))
        XCTAssertNil(try link("https://user:pass@tieba.baidu.com/p/42"))
    }

    @MainActor
    func testReaderLinkOnlyNavigatesOnDefaultAction() throws {
        let coordinator = InlineContentText.Coordinator(onOpenUser: nil, onPlainTextTap: nil)
        var navigations: [ReaderLink] = []
        let view = InlineContentTextView()
        coordinator.onOpenLink = { link, source in
            XCTAssertTrue(source === view)
            navigations.append(link)
        }
        let url = try XCTUnwrap(URL(string: "https://tieba.baidu.com/p/42"))
        let range = NSRange(location: 0, length: 1)
        XCTAssertTrue(coordinator.textView(view, shouldInteractWith: url, in: range, interaction: .presentActions))
        XCTAssertTrue(coordinator.textView(view, shouldInteractWith: url, in: range, interaction: .preview))
        XCTAssertTrue(navigations.isEmpty)
        XCTAssertFalse(coordinator.textView(view, shouldInteractWith: url, in: range, interaction: .invokeDefaultAction))
        XCTAssertEqual(navigations, [.tieba(.thread(id: 42, postID: nil))])

        let web = try XCTUnwrap(URL(string: "https://example.org/article"))
        XCTAssertFalse(coordinator.textView(view, shouldInteractWith: web, in: range, interaction: .invokeDefaultAction))
        XCTAssertEqual(navigations, [.tieba(.thread(id: 42, postID: nil)), .website(web)])
    }

    func testExternalRouteBuildsImportURLOnlyForSupportedTiebaPages() throws {
        let threadURL = try XCTUnwrap(URL(string: "https://tieba.baidu.com/p/424242?pid=99"))
        let importedThreadURL = try XCTUnwrap(ExternalRoute.importURL(forWebURL: threadURL))
        XCTAssertEqual(
            ExternalRoute.parse(importedThreadURL),
            .thread(id: 424242, postID: 99)
        )

        let forumURL = try XCTUnwrap(URL(string: "https://tieba.baidu.com/f?kw=%E6%B5%8B%E8%AF%95"))
        let importedForumURL = try XCTUnwrap(ExternalRoute.importURL(forWebURL: forumURL))
        XCTAssertEqual(ExternalRoute.parse(importedForumURL), .forum(name: "测试"))

        XCTAssertNil(ExternalRoute.importURL(forWebURL: try XCTUnwrap(URL(
            string: "https://tieba.baidu.com.evil.example/p/1"
        ))))
        XCTAssertNil(ExternalRoute.importURL(forWebURL: try XCTUnwrap(URL(
            string: "http://tieba.baidu.com/p/1"
        ))))
        XCTAssertNil(ExternalRoute.importURL(forWebURL: try XCTUnwrap(URL(
            string: "https://tieba.baidu.com/home/main"
        ))))
        XCTAssertNil(ExternalRoute.importURL(forWebURL: try XCTUnwrap(URL(
            string: "tiebapure://thread/1"
        ))))
    }

    @MainActor
    func testSafariRepliesCompleteEachRequestOnceEvenWhenTheyFinishOutOfOrder() {
        let first = NSExtensionContext()
        let second = NSExtensionContext()
        let earlier = SafariActionReply(context: first)
        let later = SafariActionReply(context: second)
        let duplicate = earlier

        XCTAssertTrue(later.takeContext() === second)
        XCTAssertTrue(earlier.takeContext() === first)
        XCTAssertNil(duplicate.takeContext())
        XCTAssertNil(later.takeContext())
    }

    func testSafariImportRetainsOnlyTheDestinationAndPreservesLiteralForumNames() throws {
        let items: [(String, ExternalRoute)] = [
            ("https://c.tieba.baidu.com/p/9734562888?share=private-value&post_id=152136707565#private-value",
             .thread(id: 9734562888, postID: 152136707565)),
            ("https://tieba.baidu.com/f?kw=C%2B%2B%26A%252F%E5%90%A7&source=private-value#private-value",
             .forum(name: "C++&A%2F吧"))
        ]
        for (address, expected) in items {
            let original = try XCTUnwrap(URL(string: address))
            let wrapped = try XCTUnwrap(ExternalRoute.importURL(forWebURL: original))
            XCTAssertEqual(ExternalRoute.parse(wrapped), expected)
            XCTAssertFalse(wrapped.absoluteString.contains("private-value"))
        }
    }

    @MainActor
    func testBundledSafariScriptAndSwiftPayloadRoundTrip() throws {
        let plugIns = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        let bundle = try XCTUnwrap(Bundle(url: plugIns.appendingPathComponent("TiebaPureOpenIn.appex")))
        let configuration = try XCTUnwrap(bundle.infoDictionary?["NSExtension"] as? [String: Any])
        let attributes = try XCTUnwrap(configuration["NSExtensionAttributes"] as? [String: Any])
        let name = try XCTUnwrap(attributes["NSExtensionJavaScriptPreprocessingFile"] as? String)
        let scriptURL = try XCTUnwrap(bundle.url(forResource: name, withExtension: "js"))
        let context = try XCTUnwrap(JSContext())
        context.evaluateScript("""
            var document = { URL: 'https://tieba.baidu.com/p/9734562888?pid=152136707565' };
            var received, opened = [], errors = [];
            var window = {
                location: { assign: function(url) { opened.push(url); } },
                alert: function(message) { errors.push(message); }
            };
            """)
        context.evaluateScript(try String(contentsOf: scriptURL, encoding: .utf8))
        context.evaluateScript("""
            ExtensionPreprocessingJS.run({completionFunction: function(payload) { received = payload; }});
            """)
        XCTAssertNil(context.exception)
        let url = try XCTUnwrap(context.evaluateScript("received.url")?.toString())
        let processed = SafariActionPayload.result(from: [
            NSExtensionJavaScriptPreprocessingResultsKey: ["url": url] as NSDictionary
        ] as NSDictionary)
        context.setObject(processed, forKeyedSubscript: "finalized" as NSString)
        context.evaluateScript("""
            ExtensionPreprocessingJS.finalize(finalized);
            ExtensionPreprocessingJS.finalize({deepLink: 'https://example.invalid', errorMessage: 'unsupported'});
            """)
        XCTAssertNil(context.exception)
        XCTAssertEqual(context.evaluateScript("opened.length")?.toInt32(), 1)
        XCTAssertEqual(context.evaluateScript("errors.join()")?.toString(), "unsupported")
        let opened = try XCTUnwrap(context.evaluateScript("opened[0]")?.toString())
        XCTAssertEqual(ExternalRoute.parse(try XCTUnwrap(URL(string: opened))),
                       .thread(id: 9734562888, postID: 152136707565))
    }

    func testSafariActionPayloadMapsPreprocessedPageIntoValidatedDeepLink() throws {
        let supportedItem: NSDictionary = [
            NSExtensionJavaScriptPreprocessingResultsKey: [
                "url": "https://tieba.baidu.com/p/424242?pid=99"
            ] as NSDictionary
        ]
        let supportedResult = SafariActionPayload.result(from: supportedItem)
        let deepLink = try XCTUnwrap(supportedResult[SafariActionPayload.deepLinkKey])
        XCTAssertEqual(
            ExternalRoute.parse(try XCTUnwrap(URL(string: deepLink))),
            .thread(id: 424242, postID: 99)
        )
        XCTAssertNil(supportedResult[SafariActionPayload.errorMessageKey])

        let deceptiveItem: NSDictionary = [
            NSExtensionJavaScriptPreprocessingResultsKey: [
                "url": "https://tieba.baidu.com.evil.example/p/424242"
            ] as NSDictionary
        ]
        let deceptiveResult = SafariActionPayload.result(from: deceptiveItem)
        XCTAssertNil(deceptiveResult[SafariActionPayload.deepLinkKey])
        XCTAssertEqual(
            deceptiveResult[SafariActionPayload.errorMessageKey],
            "当前页面不是支持的贴吧帖子或贴吧页面。"
        )

        let malformedResult = SafariActionPayload.result(from: ["url": 42] as NSDictionary)
        XCTAssertNil(malformedResult[SafariActionPayload.deepLinkKey])
        XCTAssertNotNil(malformedResult[SafariActionPayload.errorMessageKey])
    }
}
