import Foundation

enum PostMapper {
    static func blocks(from contents: [Tieba_PbContent]) -> [ContentBlock] {
        deduplicatingVoices(in: contents.flatMap(blocks))
    }

    static func subpostBlocks(
        from contents: [Tieba_PbContent],
        usersByID: [Int64: Tieba_User]
    ) -> [ContentBlock] {
        let mapped = blocks(from: contents)
        return ReplyTargetResolver(usersByID: usersByID).resolve(in: mapped)
    }

    static func blocks(from content: Tieba_PbContent) -> [ContentBlock] {
        guard TiebaContentFilter.shouldKeep(content: content) else { return [] }

        switch content.type {
        case 0, 9, 27:
            return TiebaEmoticon.blocks(from: content.text)
        case 1:
            return [.link(title: TiebaEmoticon.plainDisplayText(content.text), url: url(firstNonEmpty(content.link)))]
        case 2:
            let code = emoticonCode(from: content) ?? ""
            return code.isEmpty ? [] : [.emoticon(code: code)]
        case 3, 20:
            let size = parseSize(content.bsize, fallbackWidth: content.width, fallbackHeight: content.height)
            let thumbnailURL = url(firstNonEmpty(
                content.cdnSrc,
                content.cdnSrcActive,
                content.bigCdnSrc,
                content.bigSrc,
                content.dynamic,
                content.src,
                content.originSrc
            ))
            let originalURL = url(firstNonEmpty(
                content.originSrc,
                content.bigCdnSrc,
                content.bigSrc,
                content.cdnSrc,
                content.src
            ))
            guard thumbnailURL != nil || originalURL != nil else { return [] }
            return [.image(ImageContent(
                thumbnailURL: thumbnailURL,
                originalURL: originalURL,
                width: size.width,
                height: size.height,
                showOriginalButton: content.showOriginalBtn == 1
            ))]
        case 4:
            return [.mention(userID: content.uid == 0 ? nil : content.uid, text: content.text)]
        case 5:
            let size = parseSize(content.bsize, fallbackWidth: content.width, fallbackHeight: content.height)
            return [.video(VideoContent(
                videoURL: url(firstNonEmpty(content.link)),
                coverURL: url(firstNonEmpty(content.src, content.cdnSrc)),
                webURL: url(firstNonEmpty(content.text)),
                width: size.width,
                height: size.height,
                duration: Int(content.duringTime)
            ))]
        case 10:
            guard let voice = VoiceContent(
                md5: content.voiceMd5,
                durationMilliseconds: Int(content.duringTime)
            ) else {
                return []
            }
            return [.voice(voice)]
        default:
            return TiebaEmoticon.blocks(from: content.text)
        }
    }

    static func videoBlock(from videoInfo: Tieba_VideoInfo) -> ContentBlock? {
        guard videoInfo.videoURL.isEmpty == false || videoInfo.thumbnailURL.isEmpty == false else {
            return nil
        }

        return .video(VideoContent(
            videoURL: url(firstNonEmpty(videoInfo.videoURL)),
            coverURL: url(firstNonEmpty(videoInfo.thumbnailURL)),
            webURL: nil,
            width: Int(videoInfo.videoWidth),
            height: Int(videoInfo.videoHeight),
            duration: Int(videoInfo.videoDuration)
        ))
    }

    static func imageBlock(from media: Tieba_Media) -> ContentBlock? {
        let thumbnailURL = url(firstNonEmpty(
            media.bigPic,
            media.dynamicPic,
            media.srcPic,
            media.originPic
        ))
        let originalURL = url(firstNonEmpty(
            media.originPic,
            media.bigPic,
            media.dynamicPic,
            media.srcPic
        ))
        guard thumbnailURL != nil || originalURL != nil else { return nil }

        return .image(ImageContent(
            thumbnailURL: thumbnailURL,
            originalURL: originalURL,
            width: Int(media.width),
            height: Int(media.height),
            showOriginalButton: media.showOriginalBtn == 1
        ))
    }

    /// Both thread summaries and profile lists may repeat a content image
    /// in the media field, even swapping its thumbnail and original URLs.
    static func appendUniqueImages(from media: [Tieba_Media], to blocks: inout [ContentBlock]) {
        guard !media.isEmpty else { return }
        var seen = Set<URL>()
        func remember(_ image: ImageContent) {
            if let thumbnail = image.thumbnailURL { seen.insert(thumbnail) }
            if let original = image.originalURL { seen.insert(original) }
        }
        for case let .image(image) in blocks { remember(image) }
        for item in media {
            guard case let .image(image)? = imageBlock(from: item),
                  image.thumbnailURL.map(seen.contains) != true,
                  image.originalURL.map(seen.contains) != true else { continue }
            remember(image)
            blocks.append(.image(image))
        }
    }

    static func appendingUniqueVoices(
        from voices: [Tieba_Voice],
        to blocks: [ContentBlock]
    ) -> [ContentBlock] {
        guard !voices.isEmpty else { return blocks }
        return deduplicatingVoices(
            in: blocks + voices.compactMap { voice in
                guard let content = VoiceContent(
                    md5: voice.voiceMd5,
                    durationMilliseconds: Int(voice.duringTime)
                ) else {
                    return nil
                }
                return .voice(content)
            }
        )
    }

    static func post(from proto: Tieba_Post, usersByID: [Int64: Tieba_User], threadID: Int64) -> Post {
        post(from: proto, resolver: ReplyTargetResolver(usersByID: usersByID), threadID: threadID)
    }

    private static func post(from proto: Tieba_Post, resolver: ReplyTargetResolver, threadID: Int64) -> Post {
        let author = UserMapper.fromUser(
            proto.hasAuthor ? proto.author : Tieba_User(),
            fallbackID: proto.authorID,
            fallback: resolver.usersByID[proto.authorID]
        )

        return Post(
            id: proto.id,
            threadID: threadID == 0 ? proto.tid : threadID,
            floor: Int(proto.floor),
            author: author,
            ipAddress: firstNonEmpty(author.ipAddress, proto.lbsInfo.name),
            createdAt: proto.time == 0 ? nil : Date(timeIntervalSince1970: TimeInterval(proto.time)),
            blocks: blocks(from: proto.content),
            subpostCount: Int(proto.subPostNumber),
            likeCount: likeCount(from: proto),
            isLiked: proto.agree.hasAgree_p != 0,
            previewSubposts: proto.subPostList.subPostList
                .filter(TiebaContentFilter.shouldKeep(subpost:))
                .map { subpost($0, resolver: resolver, isPreview: true) }
        )
    }

    static func subpost(_ proto: Tieba_SubPostList, usersByID: [Int64: Tieba_User] = [:]) -> Subpost {
        subpost(proto, resolver: ReplyTargetResolver(usersByID: usersByID))
    }

    /// PBPage inserts a separate separator after the preview author.
    /// PBFloor supplies the actual body and must preserve user-entered punctuation.
    private static func previewBlocks(_ contents: [Tieba_PbContent]) -> [ContentBlock] {
        guard contents.count > 1, contents[0].type == 0 else { return blocks(from: contents) }
        switch contents[0].text {
        case " : ":
            return blocks(from: Array(contents.dropFirst()))
        case " 回复 " where contents[1].type == 4:
            return [.text("回复 ")] + blocks(from: Array(contents.dropFirst()))
        default:
            return blocks(from: contents)
        }
    }

    private static func subpost(
        _ proto: Tieba_SubPostList,
        resolver: ReplyTargetResolver,
        isPreview: Bool = false
    ) -> Subpost {
        let author = UserMapper.fromUser(
            proto.hasAuthor ? proto.author : Tieba_User(),
            fallbackID: proto.authorID,
            fallback: resolver.usersByID[proto.authorID]
        )

        return Subpost(
            id: proto.id,
            floor: Int(proto.floor),
            author: author,
            ipAddress: firstNonEmpty(author.ipAddress, proto.location.name),
            blocks: resolver.resolve(in: isPreview ? previewBlocks(proto.content) : blocks(from: proto.content)),
            createdAt: proto.time == 0 ? nil : Date(timeIntervalSince1970: TimeInterval(proto.time)),
            likeCount: Int(proto.agree.agreeNum),
            isLiked: proto.agree.hasAgree_p != 0
        )
    }

    static func subpostPage(
        from response: Tieba_PbFloor_PbFloorResponse,
        requestedPage: Int
    ) -> SubpostPage {
        let items = subposts(from: response)
        let page = response.data.page
        let current = max(requestedPage, Int(page.currentPage))
        // The service can send 29 visible replies on a 30-row page and
        // has_more = 0 even when total_page explicitly announces page two.
        let more: Bool
        if page.totalPage > 0 {
            more = current < Int(page.totalPage)
        } else if page.hasMore_p != 0 {
            more = true
        } else {
            // Older payloads omitted page information and used batches of ten.
            let size = page.pageSize > 0 ? Int(page.pageSize) : 10
            more = items.count >= size
        }
        let next = more ? TiebaPaginationPolicy.nextPage(
            requestedPage: requestedPage, responseCurrentPage: current
        ) : nil
        return SubpostPage(items: items, nextPage: next)
    }

    static func subposts(from response: Tieba_PbFloor_PbFloorResponse) -> [Subpost] {
        let protos = response.data.subpostList
        var usersByID: [Int64: Tieba_User] = [:]
        for proto in protos where proto.hasAuthor && proto.author.id > 0 {
            usersByID[proto.author.id] = proto.author
        }
        if response.data.hasPost,
           response.data.post.hasAuthor,
           response.data.post.author.id > 0 {
            usersByID[response.data.post.author.id] = response.data.post.author
        }
        // Apply local blocklists only after determining the server page boundary.
        let resolver = ReplyTargetResolver(usersByID: usersByID)
        return protos.map { subpost($0, resolver: resolver) }
    }

    static func threadPage(
        from response: Tieba_PbPage_PbPageResponse,
        requestedPage: Int = 1
    ) -> ThreadPage {
        let data = response.data
        var usersByID: [Int64: Tieba_User] = [:]
        for user in data.userList {
            usersByID[user.id] = user
        }

        let resolver = ReplyTargetResolver(usersByID: usersByID)
        let forum = ForumMapper.fromProto(data.forum)
        let thread = ThreadMapper.fromThreadInfo(data.thread, usersByID: usersByID)
        let rawMainPost = data.hasFirstFloorPost && data.firstFloorPost.id != 0
            ? data.firstFloorPost
            : data.postList.first {
                $0.floor == 1
                    && $0.id != 0
            }
        let posts = data.postList
            .filter(TiebaContentFilter.shouldKeep(post:))
            .map { post(from: $0, resolver: resolver, threadID: data.thread.id) }
            .map { enrichIPIfNeeded($0, thread: thread) }
        let mainPost = rawMainPost.map {
            enrichIPIfNeeded(
                post(from: $0, resolver: resolver, threadID: data.thread.id),
                thread: thread
            )
        }

        // A pid can jump forward. A missing or stale page number must not
        // make the reader request pages past the end. Preserve the raw number
        // for the offline consistency checks.
        let current = max(requestedPage, Int(data.page.currentPage))
        return ThreadPage(
            thread: thread,
            forum: forum,
            mainPost: mainPost,
            posts: posts,
            currentPage: Int(data.page.currentPage),
            totalPage: Int(data.page.totalPage),
            hasMore: current < Int(Int32.max) && (current < Int(data.page.totalPage) || data.page.hasMore_p != 0),
            isCollected: data.thread.collectStatus != 0
        )
    }

    private static func parseSize(
        _ value: String,
        fallbackWidth: UInt32 = 0,
        fallbackHeight: UInt32 = 0
    ) -> (width: Int, height: Int) {
        let parts = value.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        let width = parts.first ?? Int(fallbackWidth)
        let height = parts.dropFirst().first ?? Int(fallbackHeight)
        return (width, height)
    }

    private static func firstNonEmpty(_ values: String?...) -> String? {
        values.compactMap { $0 }.first { $0.isEmpty == false }
    }

    private static func emoticonCode(from content: Tieba_PbContent) -> String? {
        let candidates = [content.c, content.text]
        if let renderable = candidates.first(where: { value in
            value.isEmpty == false && TiebaEmoticon.imageName(for: value) != nil
        }) {
            return renderable
        }
        return firstNonEmpty(content.c, content.text)
    }

    private static func deduplicatingVoices(in blocks: [ContentBlock]) -> [ContentBlock] {
        var seenMD5s = Set<String>()
        return blocks.filter { block in
            guard case let .voice(voice) = block else { return true }
            return seenMD5s.insert(voice.md5).inserted
        }
    }

    private static func enrichIPIfNeeded(_ post: Post, thread: ThreadSummary) -> Post {
        guard firstNonEmpty(post.ipAddress) == nil,
              post.author.id != 0,
              post.author.id == thread.author.id,
              let threadAuthorIP = firstNonEmpty(thread.author.ipAddress) else {
            return post
        }

        var enriched = post
        enriched.ipAddress = threadAuthorIP
        return enriched
    }

    private static func likeCount(from proto: Tieba_Post) -> Int {
        if proto.agree.agreeNum != 0 {
            return Int(proto.agree.agreeNum)
        }
        if proto.postZan.zanNum != 0 {
            return Int(proto.postZan.zanNum)
        }
        return Int(proto.zan.num)
    }

    private static func url(_ value: String?) -> URL? {
        TiebaURL.make(value)
    }
}

/// Scoped to a single PBPage or PBFloor mapping. Most responses already
/// carry UIDs, so normalize names only when an unresolved mention occurs.
private final class ReplyTargetResolver {
    let usersByID: [Int64: Tieba_User]

    init(usersByID: [Int64: Tieba_User]) {
        self.usersByID = usersByID
    }

    private lazy var idsByName: [String: Int64] = {
        var result: [String: Int64] = [:]
        for user in usersByID.values where user.id > 0 {
            for name in [user.nameShow, user.name] where !name.isEmpty {
                let key = TiebaUserName.normalized(name)
                guard !key.isEmpty else { continue }
                // Zero is never a valid ID here. Keep collisions ambiguous
                // even when a third user has the same normalized name.
                if let previous = result[key], previous != user.id {
                    result[key] = 0
                } else {
                    result[key] = user.id
                }
            }
        }
        return result
    }()

    func resolve(in blocks: [ContentBlock]) -> [ContentBlock] {
        mergeAdjacentText(in: blocks).enumerated().flatMap { index, block in
            switch block {
            case let .mention(userID, text):
                guard userID == nil,
                      let resolvedID = uniqueUserID(matching: text) else {
                    return [block]
                }
                return [.mention(userID: resolvedID, text: text)]
            case let .text(text) where index == 0:
                return flattenedReplyTarget(in: text) ?? [block]
            default:
                return [block]
            }
        }
    }

    /// Some PBPage preview responses flatten `回复 用户名：正文` into a
    /// type-0 text block, while PBFloor returns a structured type-4 mention.
    /// The prefix shape alone is not proof of a reply quote — users type it
    /// too — so only the leading text block of a subpost is considered.
    /// A missing or ambiguous UID stays `nil`; the name remains a native link
    /// that can be resolved on demand instead of being rendered as plain text.
    private func flattenedReplyTarget(in text: String) -> [ContentBlock]? {
        guard text.hasPrefix("回复") else { return nil }
        let replyEnd = text.index(text.startIndex, offsetBy: 2)
        guard replyEnd < text.endIndex else { return nil }

        guard let delimiter = text[replyEnd...].firstIndex(where: {
            $0 == ":" || $0 == "："
        }) else {
            return nil
        }

        var targetStart = replyEnd
        while targetStart < delimiter, text[targetStart].isWhitespace {
            targetStart = text.index(after: targetStart)
        }
        var targetEnd = delimiter
        while targetEnd > targetStart {
            let previous = text.index(before: targetEnd)
            guard text[previous].isWhitespace else { break }
            targetEnd = previous
        }
        guard targetStart < targetEnd else { return nil }

        let displayedName = String(text[targetStart..<targetEnd])
        guard TiebaUserName.normalized(displayedName).isEmpty == false else { return nil }
        let userID = uniqueUserID(matching: displayedName)

        var result: [ContentBlock] = []
        let prefix = String(text[..<targetStart])
        if prefix.isEmpty == false {
            result.append(.text(prefix))
        }
        result.append(.mention(userID: userID, text: displayedName))
        let suffix = String(text[targetEnd...])
        if suffix.isEmpty == false {
            result.append(.text(suffix))
        }
        return result
    }

    private func mergeAdjacentText(in blocks: [ContentBlock]) -> [ContentBlock] {
        var result: [ContentBlock] = []
        var pendingText: String?
        for block in blocks {
            if case let .text(text) = block {
                if pendingText == nil { pendingText = "" }
                pendingText?.append(text)
            } else {
                if let pendingText { result.append(.text(pendingText)) }
                pendingText = nil
                result.append(block)
            }
        }
        if let pendingText { result.append(.text(pendingText)) }
        return result
    }

    private func uniqueUserID(matching displayText: String) -> Int64? {
        guard let id = idsByName[TiebaUserName.normalized(displayText)], id > 0 else { return nil }
        return id
    }
}
