import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import TiebaPure

final class ContentComposerPolicyTests: XCTestCase {
    func testReplyPhotosFitAboveKeyboardWithoutLosingTheWritingArea() {
        // The system keyboard on a 393-point wide phone left 335 points
        // for the reply fields. The old 180-point editor hid the thumbnail.
        for height in stride(from: CGFloat(300), through: 480, by: 1) {
            let layout = ContentComposerFieldLayout(
                availableHeight: height, preferredHeight: 180, labelHeight: 64, showsPhotos: true
            )
            let row: CGFloat = 88 + 4 + 10
            let content = 64 + 8 + row + layout.bodyHeight + 4 * layout.spacing
            XCTAssertLessThanOrEqual(content, height)
            XCTAssertFalse(layout.compact)
            XCTAssertTrue((8...20).contains(layout.spacing))
            XCTAssertTrue((88...180).contains(layout.bodyHeight))
            if layout.bodyHeight < 180 { XCTAssertEqual(layout.spacing, 8) }
        }
    }

    func testReplyPhotosPreserveEditorHeightInRoomyOrVeryShortWindows() {
        for photos in [true, false] {
            let roomy = ContentComposerFieldLayout(
                availableHeight: 640, preferredHeight: 180, labelHeight: 64, showsPhotos: photos
            )
            XCTAssertEqual(roomy.bodyHeight, 180)
            XCTAssertEqual(roomy.spacing, 20)
            let short = ContentComposerFieldLayout(
                availableHeight: 74, preferredHeight: 180, labelHeight: 64, showsPhotos: photos
            )
            XCTAssertTrue(short.compact)
            XCTAssertEqual(short.bodyHeight, 70)
        }
        let textOnly = ContentComposerFieldLayout(
            availableHeight: 335, preferredHeight: 180, labelHeight: 64, showsPhotos: false
        )
        XCTAssertEqual(textOnly.bodyHeight, 180)
        XCTAssertEqual(textOnly.spacing, 20)
    }

    func testReplyCaptionsCanGrowWithoutCollapsingTheEditor() {
        let larger = ContentComposerFieldLayout(
            availableHeight: 420, preferredHeight: 270, labelHeight: 96, showsPhotos: true
        )
        XCTAssertEqual(larger.bodyHeight, 182)
        XCTAssertEqual(larger.spacing, 8)
        let tallLabels = ContentComposerFieldLayout(
            availableHeight: 312, preferredHeight: 270, labelHeight: 96, showsPhotos: true
        )
        XCTAssertEqual(tallLabels.bodyHeight, 88)
        let accessibility = ContentComposerFieldLayout(
            availableHeight: 335, preferredHeight: 420, labelHeight: 152, showsPhotos: true
        )
        XCTAssertTrue(accessibility.compact)
        XCTAssertEqual(accessibility.bodyHeight, 331)
    }

    @MainActor
    func testComposerRemountKeepsOnlyThisRoutesUnsentChanges() {
        let forum = Forum(id: 42, name: "fixture", displayName: "测试吧", memberCount: 0, threadCount: 0)
        let target = ContentSubmissionTarget.newThread(in: forum)
        let attachment = ContentSubmissionImage(data: Data([7]), pixelWidth: 1, pixelHeight: 1)
        let saved = ContentDraft(
            accountID: "test", target: target, title: "原题", body: "原文",
            images: [], updatedAt: Date(timeIntervalSince1970: 12)
        )
        let route = ContentComposerRoute(target: target)
        XCTAssertTrue(route.finishDraftLoad(.loaded(saved)))
        XCTAssertEqual(route.editor.title, saved.title)
        route.editor.title = "改题"
        route.editor.bodyText = "尚未发送"
        route.editor.attachments = [attachment]
        XCTAssertFalse(route.finishDraftLoad(.loaded(saved)))
        XCTAssertFalse(route.finishDraftLoad(.damaged(.targetMetadata)))
        XCTAssertFalse(route.finishDraftLoad(.unavailable))
        XCTAssertEqual(route.draftLoadState, .loaded)

        XCTAssertEqual(route.editor.title, "改题")
        XCTAssertEqual(route.editor.bodyText, "尚未发送")
        XCTAssertEqual(route.editor.attachments, [attachment])
        XCTAssertEqual(route.draft, saved)

        let reopened = ContentComposerRoute(target: target)
        XCTAssertTrue(reopened.finishDraftLoad(.loaded(saved)))
        XCTAssertNotEqual(route, reopened)
        XCTAssertEqual(reopened.editor.bodyText, saved.body)
        XCTAssertTrue(reopened.editor.attachments.isEmpty)
    }

    @MainActor
    func testComposerSelectionsStayWithTheirFieldAndExactDraftText() {
        let editor = ContentComposerEditor()
        editor.title = "e\u{301}中"
        editor.bodyText = "前👩🏽‍💻后"
        let caret = editor.title.index(after: editor.title.startIndex)
        let emoji = editor.bodyText.index(after: editor.bodyText.startIndex)..<editor.bodyText.index(before: editor.bodyText.endIndex)
        editor.rememberSelection(caret..<caret, in: .title)
        editor.rememberSelection(emoji, in: .body)
        XCTAssertEqual(editor.selection(in: .title), caret..<caret)
        XCTAssertEqual(editor.selection(in: .body), emoji)

        editor.title = "é中"
        XCTAssertNil(editor.selection(in: .title))
        XCTAssertEqual(editor.selection(in: .body), emoji)
        editor.bodyText += "[表情]"
        XCTAssertNil(editor.selection(in: .body))
        editor.bodyText = ""
        editor.rememberSelection(emoji, in: .body)
        XCTAssertNil(editor.selection(in: .body))

        editor.rememberSelection(editor.title.startIndex..<editor.title.endIndex, in: .title)
        let sameTitle = editor.title
        editor.restore(nil, kind: .newThread)
        editor.title = sameTitle
        XCTAssertNil(editor.selection(in: .title))
        XCTAssertNil(ContentComposerEditor().selection(in: .body))
    }

    @MainActor
    func testTemporaryEditorNeverRestoresOrReplacesTheUnderlyingDraftOnRemount() {
        let forum = Forum(id: 42, name: "fixture", displayName: "测试吧", memberCount: 0, threadCount: 0)
        let route = ContentComposerRoute(target: .newThread(in: forum))
        route.draftLoadState = .temporary
        route.editor.bodyText = "仅本次"
        XCTAssertFalse(route.finishDraftLoad(.loaded(nil)))
        XCTAssertFalse(route.finishDraftLoad(.damaged(.attachmentContainer)))
        XCTAssertFalse(route.finishDraftLoad(.unavailable))
        XCTAssertEqual(route.draftLoadState, .temporary)
        XCTAssertFalse(route.draftLoadState.allowsDraftChanges)
        XCTAssertEqual(route.editor.bodyText, "仅本次")
        XCTAssertNil(route.draft)
    }

    @MainActor
    func testPhotoImportKeepsProgressAcrossSheetsAndAllowsRetryAfterCancellation() async throws {
        let editor = ContentComposerEditor()
        let image = ContentSubmissionImage(data: Data([7]), pixelWidth: 1, pixelHeight: 1)
        let task = try XCTUnwrap(editor.importPhotos(count: 2, kind: .threadReply) { index in
            if index == 0 { throw CancellationError() }
            return image
        })
        XCTAssertEqual(editor.photoLoadProgress?.total, 2)
        XCTAssertNil(editor.importPhotos(count: 1, kind: .threadReply) { _ in image })
        await task.value
        XCTAssertEqual(editor.attachments, [image])
        XCTAssertNil(editor.photoLoadProgress)
        XCTAssertNil(editor.attachmentErrorMessage)

        let retry = try XCTUnwrap(editor.importPhotos(count: 1, kind: .threadReply) { _ in image })
        await retry.value
        XCTAssertEqual(editor.attachments.count, 2)
        XCTAssertNil(editor.photoLoadProgress)
    }

    @MainActor
    func testCancelledBatchAndClosedEditorNeverApplyPendingPhotos() async throws {
        let image = ContentSubmissionImage(data: Data([8]), pixelWidth: 1, pixelHeight: 1)
        var editor: ContentComposerEditor? = ContentComposerEditor()
        let task = try XCTUnwrap(editor?.importPhotos(count: 1, kind: .threadReply) { _ in image })
        task.cancel()
        await task.value
        XCTAssertNil(editor?.photoLoadProgress)
        XCTAssertTrue(editor?.attachments.isEmpty == true)

        let retry = try XCTUnwrap(editor?.importPhotos(count: 1, kind: .threadReply) { _ in image })
        editor = nil
        // The route was the only owner. Releasing it cancels the pending import.
        XCTAssertTrue(retry.isCancelled)
        await retry.value
    }

    @MainActor
    func testPhotoImportRespectsCapacityAndClearsErrorOnNextSelection() async throws {
        let editor = ContentComposerEditor()
        let image = ContentSubmissionImage(data: Data([9]), pixelWidth: 1, pixelHeight: 1)
        XCTAssertNil(editor.importPhotos(count: 1, kind: .newThread) { _ in image })
        editor.attachments = Array(repeating: image, count: ContentSubmissionPolicy.maximumImages - 1)
        let failed = try XCTUnwrap(editor.importPhotos(count: 4, kind: .threadReply) { index in
            XCTAssertEqual(index, 0)
            throw ContentSubmissionValidationError.invalidImage
        })
        XCTAssertEqual(editor.photoLoadProgress?.total, 1)
        await failed.value
        XCTAssertNotNil(editor.attachmentErrorMessage)
        XCTAssertNil(editor.photoLoadProgress)
        let retry = try XCTUnwrap(editor.importPhotos(count: 2, kind: .threadReply) { _ in image })
        await retry.value
        XCTAssertNil(editor.attachmentErrorMessage)
        XCTAssertEqual(editor.attachments.count, ContentSubmissionPolicy.maximumImages)
    }

    func testForumResolverUsesKnownIDAndRequiresForumName() {
        let known = Forum(
            id: 42,
            name: "fixture",
            displayName: "夹具吧",
            memberCount: 0,
            threadCount: 0
        )
        XCTAssertEqual(ContentSubmissionForumResolver.resolve(known, fallbackID: nil)?.id, 42)

        let idOnly = Forum(
            id: 0,
            name: "fixture",
            displayName: "夹具吧",
            memberCount: 0,
            threadCount: 0
        )
        XCTAssertEqual(ContentSubmissionForumResolver.resolve(idOnly, fallbackID: 84)?.id, 84)
        XCTAssertNil(ContentSubmissionForumResolver.resolve(idOnly, fallbackID: nil))

        let unnamed = Forum(
            id: 42,
            name: "  ",
            displayName: "夹具吧",
            memberCount: 0,
            threadCount: 0
        )
        XCTAssertNil(ContentSubmissionForumResolver.resolve(unnamed, fallbackID: 84))
    }

    func testTitleIsOnlyShownForNewThreads() {
        XCTAssertTrue(ContentComposerPolicy.showsTitle(for: .newThread))
        XCTAssertFalse(ContentComposerPolicy.showsTitle(for: .threadReply))
        XCTAssertFalse(ContentComposerPolicy.showsTitle(for: .postReply))
        XCTAssertFalse(ContentComposerPolicy.showsTitle(for: .subpostReply))
    }

    func testRemainingImageSlotsAreClampedToPolicyRange() {
        XCTAssertEqual(
            ContentComposerPolicy.remainingImageSlots(currentCount: -1, kind: .threadReply),
            ContentSubmissionPolicy.maximumImages
        )
        XCTAssertEqual(
            ContentComposerPolicy.remainingImageSlots(currentCount: 3, kind: .threadReply),
            ContentSubmissionPolicy.maximumImages - 3
        )
        XCTAssertEqual(
            ContentComposerPolicy.remainingImageSlots(
                currentCount: ContentSubmissionPolicy.maximumImages + 1,
                kind: .threadReply
            ),
            0
        )
        XCTAssertEqual(
            ContentComposerPolicy.remainingImageSlots(currentCount: 0, kind: .newThread),
            0
        )
    }

    func testEmoticonInsertionSeparatesTokenFromExistingText() {
        XCTAssertEqual(ContentComposerPolicy.appendingEmoticon("#(滑稽)", to: ""), "#(滑稽)")
        XCTAssertEqual(ContentComposerPolicy.appendingEmoticon("#(滑稽)", to: "正文"), "正文 #(滑稽)")
        XCTAssertEqual(ContentComposerPolicy.appendingEmoticon("#(滑稽)", to: "正文\n"), "正文\n#(滑稽)")
    }

    func testValidationMessageUsesSubmissionContract() {
        var request = ContentSubmissionRequest(
            target: makeTarget(kind: .newThread),
            title: "",
            body: "正文",
            images: []
        )

        XCTAssertEqual(ContentComposerPolicy.validationMessage(for: request), "请输入帖子标题。")

        request.title = "标题"
        XCTAssertNil(ContentComposerPolicy.validationMessage(for: request))

        request.body = ""
        XCTAssertEqual(ContentComposerPolicy.validationMessage(for: request), "请输入正文或添加图片。")
    }

    func testValidationRejectsNonImageMIMEType() {
        let request = ContentSubmissionRequest(
            target: makeTarget(kind: .threadReply),
            title: "",
            body: "正文",
            images: [ContentSubmissionImage(
                data: Data([0x01]),
                pixelWidth: 1,
                pixelHeight: 1,
                mimeType: "text/plain"
            )]
        )

        XCTAssertEqual(ContentComposerPolicy.validationMessage(for: request), "所选图片无法读取，请重新选择。")
    }

    func testValidationInspectsBytesInsteadOfTrustingClaimedMetadata() throws {
        let data = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        ))
        let metadata = try ContentSubmissionImageInspector.inspect(data)
        XCTAssertEqual(metadata.pixelWidth, 1)
        XCTAssertEqual(metadata.pixelHeight, 1)
        XCTAssertEqual(metadata.mimeType, "image/png")

        let reply = ContentSubmissionRequest(
            target: makeTarget(kind: .threadReply),
            title: "",
            body: "正文",
            images: [ContentSubmissionImage(
                data: data,
                pixelWidth: 99_999,
                pixelHeight: 99_999,
                mimeType: "image/jpeg"
            )]
        )
        XCTAssertNoThrow(try ContentSubmissionPolicy.validateForNetwork(reply))

        var corrupt = reply
        corrupt.images[0].data = Data([0xff, 0xd8, 0xff])
        XCTAssertThrowsError(try ContentSubmissionPolicy.validateForNetwork(corrupt)) { error in
            XCTAssertEqual(error as? ContentSubmissionValidationError, .invalidImage)
        }
    }

    func testNewThreadRejectsImagesBeforeAnyNetworkWrite() throws {
        let data = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        ))
        let request = ContentSubmissionRequest(
            target: makeTarget(kind: .newThread),
            title: "标题",
            body: "正文",
            images: [ContentSubmissionImage(
                data: data,
                pixelWidth: 1,
                pixelHeight: 1,
                mimeType: "image/png"
            )]
        )
        XCTAssertEqual(
            ContentComposerPolicy.validationMessage(for: request),
            "当前发布新主题仅支持文字和贴吧表情。"
        )
    }

    func testRiskAcknowledgementIsExplicitAndPersistent() throws {
        let suiteName = "dev.infinityf4p.tiebapure.composer-risk-tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        ContentSubmissionRiskPolicy.reset(defaults: defaults)
        XCTAssertFalse(ContentSubmissionRiskPolicy.hasAcknowledged(defaults: defaults))

        ContentSubmissionRiskPolicy.acknowledge(defaults: defaults)
        XCTAssertTrue(ContentSubmissionRiskPolicy.hasAcknowledged(defaults: defaults))

        ContentSubmissionRiskPolicy.reset(defaults: defaults)
        XCTAssertFalse(ContentSubmissionRiskPolicy.hasAcknowledged(defaults: defaults))
    }

    func testLegacyRiskAcknowledgementDoesNotSuppressCurrentWarning() throws {
        let suiteName = "dev.infinityf4p.tiebapure.composer-risk-legacy-tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(true, forKey: "TiebaPure.contentSubmissionRiskAcknowledged.v1")

        XCTAssertFalse(ContentSubmissionRiskPolicy.hasAcknowledged(defaults: defaults))
    }

    func testImageDimensionsFollowEXIFOrientation() {
        let upright = ContentSubmissionImageInspector.displayPixelDimensions(
            width: 4_032,
            height: 3_024,
            orientation: 1
        )
        XCTAssertEqual(upright.width, 4_032)
        XCTAssertEqual(upright.height, 3_024)

        let rotated = ContentSubmissionImageInspector.displayPixelDimensions(
            width: 4_032,
            height: 3_024,
            orientation: 6
        )
        XCTAssertEqual(rotated.width, 3_024)
        XCTAssertEqual(rotated.height, 4_032)

        XCTAssertEqual(
            ContentSubmissionImageInspector.displayPixelDimensions(
                width: 4_032,
                height: 3_024,
                orientation: 8
            ).height,
            4_032
        )
    }

    func testSelectedImageBytesStripEXIFGPSAndNormalizeOrientationBeforeDrafting() throws {
        let sourceImage = try Self.makeCGImage(width: 2, height: 1, includesAlpha: false)
        let sourceData = try Self.makeImageData(
            image: sourceImage,
            typeIdentifier: UTType.jpeg.identifier,
            properties: [
                kCGImagePropertyOrientation: 6,
                kCGImagePropertyGPSDictionary: [
                    kCGImagePropertyGPSLatitude: 22.5431,
                    kCGImagePropertyGPSLatitudeRef: "N",
                    kCGImagePropertyGPSLongitude: 114.0579,
                    kCGImagePropertyGPSLongitudeRef: "E"
                ],
                kCGImagePropertyExifDictionary: [
                    kCGImagePropertyExifDateTimeOriginal: "2026:08:08 12:34:56",
                    kCGImagePropertyExifUserComment: "fixture-private-metadata"
                ]
            ]
        )
        let sourceProperties = try Self.imageProperties(sourceData)
        XCTAssertNotNil(sourceProperties[kCGImagePropertyGPSDictionary])
        XCTAssertNotNil(sourceProperties[kCGImagePropertyExifDictionary])

        let image = try ContentComposerImageDecoder.decode(sourceData)
        let sanitizedProperties = try Self.imageProperties(image.data)

        XCTAssertNil(sanitizedProperties[kCGImagePropertyGPSDictionary])
        XCTAssertNil(sanitizedProperties[kCGImagePropertyIPTCDictionary])
        let sanitizedEXIF = sanitizedProperties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        XCTAssertNil(sanitizedEXIF?[kCGImagePropertyExifDateTimeOriginal])
        XCTAssertNil(sanitizedEXIF?[kCGImagePropertyExifUserComment])
        XCTAssertEqual((sanitizedProperties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1, 1)
        XCTAssertEqual(image.pixelWidth, 1)
        XCTAssertEqual(image.pixelHeight, 2)
        XCTAssertEqual(image.mimeType, "image/jpeg")
        XCTAssertNil(image.data.range(of: Data("fixture-private-metadata".utf8)))

        let draftBlob = try ContentDraftImageBlobCodec.encode([image])
        let restoredDraftImage = try XCTUnwrap(ContentDraftImageBlobCodec.decode(draftBlob).first)
        XCTAssertEqual(restoredDraftImage.data, image.data)
        XCTAssertNil(draftBlob.range(of: Data("fixture-private-metadata".utf8)))

        // The upload contract base64-encodes `ContentSubmissionImage.data`
        // without substituting the original PhotosPicker payload.
        let uploadBytes = try XCTUnwrap(Data(base64Encoded: image.data.base64EncodedString()))
        XCTAssertEqual(uploadBytes, image.data)
        XCTAssertNil(uploadBytes.range(of: Data("fixture-private-metadata".utf8)))
    }

    func testSelectedTransparentPNGKeepsAlphaAfterMetadataSanitization() throws {
        let sourceImage = try Self.makeCGImage(width: 2, height: 2, includesAlpha: true)
        let sourceData = try Self.makeImageData(
            image: sourceImage,
            typeIdentifier: UTType.png.identifier,
            properties: [:]
        )

        let image = try ContentComposerImageDecoder.decode(sourceData)
        let sanitizedSource = try XCTUnwrap(CGImageSourceCreateWithData(image.data as CFData, nil))
        let sanitizedImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(sanitizedSource, 0, nil))

        XCTAssertEqual(image.mimeType, "image/png")
        switch sanitizedImage.alphaInfo {
        case .alphaOnly, .first, .last, .premultipliedFirst, .premultipliedLast:
            break
        case .none, .noneSkipFirst, .noneSkipLast:
            XCTFail("Sanitization must preserve transparency")
        @unknown default:
            XCTFail("Unexpected alpha representation")
        }
    }

    private func makeTarget(kind: ContentSubmissionKind) -> ContentSubmissionTarget {
        ContentSubmissionTarget(
            kind: kind,
            forumID: 1,
            forumName: "fixture",
            forumDisplayName: "测试吧",
            threadID: kind == .newThread ? nil : 2,
            threadTitle: "测试帖子",
            parentPostID: nil,
            parentFloor: nil,
            subpostID: nil,
            replyUserID: nil,
            replyUserDisplayName: nil
        )
    }

    private static func makeCGImage(
        width: Int,
        height: Int,
        includesAlpha: Bool
    ) throws -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let alphaInfo: CGImageAlphaInfo = includesAlpha ? .premultipliedLast : .noneSkipLast
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.union(
            CGBitmapInfo(rawValue: alphaInfo.rawValue)
        )
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ))
        if includesAlpha {
            context.clear(CGRect(x: 0, y: 0, width: width, height: height))
            context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 0.5))
        } else {
            context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
        }
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    private static func makeImageData(
        image: CGImage,
        typeIdentifier: String,
        properties: [CFString: Any]
    ) throws -> Data {
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(
            data,
            typeIdentifier as CFString,
            1,
            nil
        ))
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private static func imageProperties(_ data: Data) throws -> [CFString: Any] {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        return try XCTUnwrap(
            CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        )
    }
}
