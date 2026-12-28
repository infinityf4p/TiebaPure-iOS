import Foundation
import os

struct SavedThreadPost: Identifiable, Equatable, Codable, Sendable {
    var post: Post
    var subposts: [Subpost]

    var id: UInt64 { post.id }

    var displayPost: Post {
        var value = post
        value.subpostCount = subposts.count
        value.previewSubposts = Array(subposts.prefix(3))
        return value
    }
}

struct SavedThreadSnapshot: Identifiable, Equatable, Codable, Sendable {
    static let currentFormatVersion = 2

    var formatVersion: Int = currentFormatVersion
    var thread: ThreadSummary
    var forum: Forum
    var posts: [SavedThreadPost]
    var savedAt: Date
    var mediaMode: SavedThreadMediaMode?
    var mediaAssets: [SavedThreadMediaAsset]?
    var latestCheckedAt: Date?
    var latestReplyCount: Int?

    var id: Int64 { thread.id }
    var mainPost: SavedThreadPost? { posts.first { $0.post.floor == 1 } }
    var replyCount: Int { posts.reduce(0) { $0 + ($1.post.floor == 1 ? 0 : 1) } }
    var subpostCount: Int { posts.reduce(0) { $0 + $1.subposts.count } }
    var effectiveMediaMode: SavedThreadMediaMode { mediaMode ?? .textOnly }
    var effectiveMediaAssets: [SavedThreadMediaAsset] { mediaAssets ?? [] }
    var newReplyCount: Int {
        guard let latestReplyCount, latestReplyCount > 0 else { return 0 }
        return max(latestReplyCount - max(thread.replyCount, 0), 0)
    }

    func validated() throws -> SavedThreadSnapshot {
        guard (1...Self.currentFormatVersion).contains(formatVersion) else {
            throw SavedThreadError.unsupportedFormat
        }
        let mainPosts = posts.filter { $0.post.floor == 1 }
        guard thread.id > 0,
              forum.id > 0,
              mainPosts.count == 1,
              let mainPost = mainPosts.first,
              mainPost.post.id > 0,
              mainPost.post.threadID == thread.id,
              posts.allSatisfy({ savedPost in
                  savedPost.post.id > 0
                      && savedPost.post.threadID == thread.id
                      && savedPost.post.floor > 0
                      // pb/floor omits child floor numbers on ordinary replies.
                      // The positive ID still identifies each child uniquely.
                      && savedPost.subposts.allSatisfy { $0.id > 0 && $0.floor >= 0 }
                      && Set(savedPost.subposts.map(\.id)).count == savedPost.subposts.count
              }),
              thread.replyCount >= 0,
              (latestReplyCount ?? 0) >= 0 else {
            throw SavedThreadError.incompleteThread
        }
        let postIDs = posts.map(\.post.id)
        let postFloors = posts.map(\.post.floor)
        let subpostIDs = posts.flatMap { $0.subposts.map(\.id) }
        guard Set(postIDs).count == postIDs.count,
              Set(postFloors).count == postFloors.count,
              Set(subpostIDs).count == subpostIDs.count else {
            throw SavedThreadError.inconsistentPagination
        }
        guard effectiveMediaAssets.allSatisfy(\.isValid) else {
            throw SavedThreadError.invalidMediaManifest
        }
        let groupedFiles = Dictionary(grouping: effectiveMediaAssets, by: \.fileName)
        guard groupedFiles.values.allSatisfy({ assets in
            guard let first = assets.first else { return false }
            return assets.allSatisfy {
                $0.byteCount == first.byteCount && $0.sha256 == first.sha256
            }
        }) else {
            throw SavedThreadError.invalidMediaManifest
        }
        let groupedSources = Dictionary(
            grouping: effectiveMediaAssets.flatMap { asset in
                asset.sourceIdentities.map { ($0, asset) }
            },
            by: { $0.0 }
        )
        guard groupedSources.values.allSatisfy({ values in
            guard let first = values.first?.1 else { return false }
            return values.allSatisfy {
                $0.1.byteCount == first.byteCount && $0.1.sha256 == first.sha256
            }
        }) else {
            throw SavedThreadError.invalidMediaManifest
        }
        var uniqueMediaBytes = 0
        for asset in groupedFiles.values.compactMap(\.first) {
            let (next, overflow) = uniqueMediaBytes.addingReportingOverflow(asset.byteCount)
            guard overflow == false else {
                throw SavedThreadError.invalidMediaManifest
            }
            uniqueMediaBytes = next
        }
        guard uniqueMediaBytes <= SavedThreadPolicy.maximumMediaBytesPerThread,
              effectiveMediaMode != .textOnly || effectiveMediaAssets.isEmpty else {
            throw SavedThreadError.invalidMediaManifest
        }
        var result = self
        result.formatVersion = Self.currentFormatVersion
        result.mediaMode = effectiveMediaMode
        result.mediaAssets = effectiveMediaAssets
        return result
    }
}

enum SavedThreadError: LocalizedError, Equatable {
    case persistenceUnavailable
    case incompleteThread
    case inconsistentPagination
    case tooManyPages
    case unsupportedFormat
    case invalidMediaManifest
    case mediaDownloadFailed
    case mediaStorageLimitExceeded
    case backupStorageLimitExceeded
    case invalidBackup

    var errorDescription: String? {
        switch self {
        case .persistenceUnavailable:
            return "本机保存空间暂不可用。"
        case .incompleteThread:
            return "没有拿到完整主楼，未写入本地保存。"
        case .inconsistentPagination:
            return "帖子分页在保存期间发生变化，请稍后重试。"
        case .tooManyPages:
            return "帖子页数超出本机保存上限。"
        case .unsupportedFormat:
            return "本地保存的数据版本无法读取。"
        case .invalidMediaManifest:
            return "离线媒体清单已损坏。"
        case .mediaDownloadFailed:
            return "部分媒体无法安全下载，原有保存未被覆盖。"
        case .mediaStorageLimitExceeded:
            return "这个帖子的离线媒体超过 512 MB 保存上限。"
        case .backupStorageLimitExceeded:
            return "备份内容超过 128 MB。请减少完整媒体保存后再试。"
        case .invalidBackup:
            return "备份文件无效或已损坏。"
        }
    }
}

enum SavedThreadPolicy {
    static let maximumSavedThreads = 100
    static let maximumThreadPages = 10_000
    static let maximumSubpostPages = 10_000
    static let maximumStorageByteCount = 128 * 1_024 * 1_024
    static let maximumMediaBytesPerThread = 512 * 1_024 * 1_024
    // FileDocument materializes package contents while handing them to the
    // document picker. Keep a hard ceiling that remains safe on older devices.
    static let maximumBackupBytes = 128 * 1_024 * 1_024
    static let maximumBackupEntries = 5_000
}

@MainActor
final class SavedThreadStore: ObservableObject {
    static let shared = SavedThreadStore()

    private struct MutationResult: Sendable {
        var entries: [SavedThreadSnapshot]
        var revision: Int
        var updatedThreads = 0
    }

    // The asynchronous actor and the synchronous startup path both use this
    // writer. The file, media rotation and publication revision form one unit.
    private final class MutationCoordinator: @unchecked Sendable {
        private let lock = NSLock()
        private var revision = 0

        private let file: SecureCodableFile<[SavedThreadSnapshot]>
        private let mediaStore: SavedThreadMediaStore
        // Never hold the file lock during network or media capture. A newer
        // request for this same thread supersedes the old one immediately.
        private let pending = OSAllocatedUnfairLock(initialState: [Int64: UUID]())

        init(file: SecureCodableFile<[SavedThreadSnapshot]>, mediaStore: SavedThreadMediaStore) {
            self.file = file
            self.mediaStore = mediaStore
        }

        func beginSave(threadID: Int64) -> UUID {
            let token = UUID()
            pending.withLock { $0[threadID] = token }
            return token
        }

        func checkSave(threadID: Int64, token: UUID) throws {
            try Task.checkCancellation()
            guard pending.withLock({ $0[threadID] == token }) else { throw CancellationError() }
        }

        func finishSave(threadID: Int64, token: UUID) {
            pending.withLock { requests in
                if requests[threadID] == token { requests[threadID] = nil }
            }
        }

        private func perform(
            _ body: () throws -> [SavedThreadSnapshot]
        ) rethrows -> MutationResult {
            lock.lock()
            defer { lock.unlock() }
            let entries = try body()
            revision &+= 1
            return MutationResult(entries: entries, revision: revision)
        }

        func save(
            _ snapshot: SavedThreadSnapshot,
            preparedMedia: PreparedSavedThreadMedia?,
            token: UUID
        ) throws -> MutationResult {
            try perform {
                do {
                    try checkSave(threadID: snapshot.id, token: token)
                    let validated = try snapshot.validated()
                    try preparedMedia?.commit()
                    let updated = try file.update(default: []) { values in
                        values.removeAll { $0.id == validated.id }
                        values.insert(validated, at: 0)
                        values = Array(
                            try SavedThreadStore.normalized(values)
                                .prefix(SavedThreadPolicy.maximumSavedThreads)
                        )
                    }
                    preparedMedia?.finish()
                    if validated.effectiveMediaMode == .textOnly {
                        try? mediaStore.remove(threadID: validated.id)
                    }
                    mediaStore.removeOrphans(keeping: Set(updated.map(\.id)))
                    return updated
                } catch {
                    preparedMedia?.rollback()
                    throw error
                }
            }
        }

        func recordUpdateChecks(
            _ latestReplyCounts: [Int64: Int],
            checking baselines: [Int64: SavedThreadSnapshot],
            checkedAt: Date
        ) throws -> MutationResult {
            var updated = 0
            var result = try perform {
                try Task.checkCancellation()
                return try file.update(default: []) { values in
                    for index in values.indices {
                        let value = values[index]
                        guard let latest = latestReplyCounts[value.id],
                              baselines[value.id] == value else { continue }
                        if latest > value.thread.replyCount { updated += 1 }
                        values[index].latestCheckedAt = checkedAt
                        values[index].latestReplyCount = max(latest, values[index].thread.replyCount)
                    }
                    values = try SavedThreadStore.normalized(values)
                }
            }
            result.updatedThreads = updated
            return result
        }

        func remove(threadID: Int64) throws -> MutationResult {
            try perform {
                try Task.checkCancellation()
                let updated = try file.update(default: []) { values in
                    values.removeAll { $0.id == threadID }
                    values = try SavedThreadStore.normalized(values)
                }
                pending.withLock { $0[threadID] = nil }
                try? mediaStore.remove(threadID: threadID)
                mediaStore.removeOrphans(keeping: Set(updated.map(\.id)))
                return updated
            }
        }

        func clear() throws -> MutationResult {
            try perform {
                try Task.checkCancellation()
                try file.replace([])
                pending.withLock { $0.removeAll() }
                try? mediaStore.clear()
                return []
            }
        }

        func importBackup(
            snapshots: [SavedThreadSnapshot],
            mediaFiles: [Int64: [String: Data]],
            replacingExisting: Bool
        ) throws -> MutationResult {
            try Task.checkCancellation()
            guard (1...SavedThreadPolicy.maximumSavedThreads).contains(snapshots.count),
                  Set(snapshots.map(\.id)).count == snapshots.count else {
                throw SavedThreadError.invalidBackup
            }
            // Validate and stage on the mutation actor, outside the file lock.
            // Cancellation of the caller also stops preparation between posts.
            let imported = try SavedThreadStore.normalized(snapshots)
            var prepared: [PreparedSavedThreadMedia] = []
            defer { prepared.reversed().forEach { $0.rollback() } }
            for snapshot in imported {
                try Task.checkCancellation()
                prepared.append(try mediaStore.prepareImport(
                    snapshot: snapshot,
                    files: mediaFiles[snapshot.id] ?? [:]
                ))
            }
            return try perform {
                try Task.checkCancellation()
                let existing = try SavedThreadStore.normalized(file.load() ?? [])
                let plan = try SavedThreadStore.backupImportPlan(
                    imported: imported,
                    existing: existing,
                    replacingExisting: replacingExisting
                )
                let preparedBySnapshot = Array(zip(imported, prepared))
                let selected = preparedBySnapshot.compactMap { snapshot, media in
                    plan.importedThreadIDs.contains(snapshot.id) ? media : nil
                }
                preparedBySnapshot
                    .filter { plan.importedThreadIDs.contains($0.0.id) == false }
                    .forEach { $0.1.rollback() }

                do {
                    try selected.forEach { try $0.commit() }
                    try file.replace(plan.entries)
                    pending.withLock { requests in
                        if replacingExisting {
                            requests.removeAll()
                        } else {
                            for id in plan.importedThreadIDs { requests[id] = nil }
                        }
                    }
                    selected.forEach { $0.finish() }
                    plan.entries
                        .filter { $0.effectiveMediaMode == .textOnly }
                        .forEach { try? mediaStore.remove(threadID: $0.id) }
                    mediaStore.removeOrphans(keeping: Set(plan.entries.map(\.id)))
                    return plan.entries
                } catch {
                    selected.reversed().forEach { $0.rollback() }
                    throw error
                }
            }
        }
    }

    private actor MutationActor {
        let writer: MutationCoordinator

        init(writer: MutationCoordinator) {
            self.writer = writer
        }

        func perform(
            _ operation: @Sendable (MutationCoordinator) throws -> MutationResult
        ) rethrows -> MutationResult {
            try operation(writer)
        }
    }

    @Published private(set) var entries: [SavedThreadSnapshot] = []
    @Published private(set) var persistenceError: String?

    private var mutationActor: MutationActor?
    private var appliedMutationRevision = 0
    let mediaStore: SavedThreadMediaStore

    private struct BackupImportPlan {
        var entries: [SavedThreadSnapshot]
        var importedThreadIDs: Set<Int64>
    }

    init(
        baseDirectoryURL: URL? = nil,
        fileManager: FileManager = .default
    ) {
        mediaStore = (try? SavedThreadMediaStore(
            baseDirectoryURL: baseDirectoryURL,
            fileManager: fileManager
        )) ?? .unavailable
        do {
            let location = try SecurePersistenceLocation.applicationSupport(
                fileManager: fileManager,
                baseDirectoryURL: baseDirectoryURL
            )
            let file = try SecureCodableFile<[SavedThreadSnapshot]>(
                directoryURL: location.directoryURL,
                fileName: "saved-threads.json",
                fileManager: fileManager,
                maximumByteCount: SavedThreadPolicy.maximumStorageByteCount
            )
            mutationActor = MutationActor(writer: MutationCoordinator(file: file, mediaStore: mediaStore))
            entries = try Self.normalized(file.load() ?? [])
            do {
                try mediaStore.repairStorage(snapshots: entries)
            } catch {
                persistenceError = error.localizedDescription
            }
        } catch {
            mutationActor = nil
            persistenceError = error.localizedDescription
        }
    }

    func contains(threadID: Int64) -> Bool {
        entries.contains { $0.id == threadID }
    }

    func snapshot(threadID: Int64) -> SavedThreadSnapshot? {
        entries.first { $0.id == threadID }
    }

    private func perform(
        _ operation: @Sendable (MutationCoordinator) throws -> MutationResult
    ) async throws -> MutationResult {
        guard let mutationActor else { throw SavedThreadError.persistenceUnavailable }
        do {
            let result = try await mutationActor.perform(operation)
            apply(result)
            return result
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            persistenceError = error.localizedDescription
            throw error
        }
    }

    @discardableResult
    func captureAndSave(
        threadID: Int64,
        mode: SavedThreadMediaMode,
        capture: () async throws -> SavedThreadSnapshot
    ) async throws -> SavedThreadSnapshot {
        guard let writer = mutationActor?.writer else { throw SavedThreadError.persistenceUnavailable }
        try Task.checkCancellation()
        let token = writer.beginSave(threadID: threadID)
        defer { writer.finishSave(threadID: threadID, token: token) }
        var snapshot = try await capture()
        try writer.checkSave(threadID: threadID, token: token)
        guard snapshot.id == threadID else { throw SavedThreadError.inconsistentPagination }
        let prepared = try await mediaStore.prepareCapture(snapshot: snapshot, mode: mode)
        defer { prepared.rollback() }
        snapshot.mediaMode = mode
        snapshot.mediaAssets = prepared.assets
        snapshot.latestCheckedAt = nil
        snapshot.latestReplyCount = nil
        _ = try await perform { [snapshot] in
            try $0.save(snapshot, preparedMedia: prepared, token: token)
        }
        return snapshot
    }

    func save(_ snapshot: SavedThreadSnapshot, preparedMedia: PreparedSavedThreadMedia? = nil) throws {
        guard let writer = mutationActor?.writer else {
            preparedMedia?.rollback()
            throw SavedThreadError.persistenceUnavailable
        }
        let token = writer.beginSave(threadID: snapshot.id)
        defer { writer.finishSave(threadID: snapshot.id, token: token) }
        apply(try writer.save(snapshot, preparedMedia: preparedMedia, token: token))
    }

    func saveWithoutBlocking(
        _ snapshot: SavedThreadSnapshot,
        preparedMedia: PreparedSavedThreadMedia?
    ) async throws {
        guard let writer = mutationActor?.writer else {
            preparedMedia?.rollback()
            throw SavedThreadError.persistenceUnavailable
        }
        let token = writer.beginSave(threadID: snapshot.id)
        defer { writer.finishSave(threadID: snapshot.id, token: token) }
        _ = try await perform { try $0.save(snapshot, preparedMedia: preparedMedia, token: token) }
    }

    func recordUpdateCheck(
        threadID: Int64,
        latestReplyCount: Int,
        checkedAt: Date = Date()
    ) throws {
        guard let writer = mutationActor?.writer else { throw SavedThreadError.persistenceUnavailable }
        guard let entry = snapshot(threadID: threadID) else { return }
        apply(try writer.recordUpdateChecks(
            [threadID: latestReplyCount], checking: [threadID: entry], checkedAt: checkedAt
        ))
    }

    @discardableResult
    func recordUpdateChecksWithoutBlocking(
        _ latestReplyCounts: [Int64: Int],
        checking snapshots: [SavedThreadSnapshot],
        checkedAt: Date = Date()
    ) async throws -> Int {
        guard !latestReplyCounts.isEmpty else { return 0 }
        let baselines = Dictionary(snapshots.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let result = try await perform {
            try $0.recordUpdateChecks(latestReplyCounts, checking: baselines, checkedAt: checkedAt)
        }
        return result.updatedThreads
    }

    func importBackupWithoutBlocking(
        snapshots: [SavedThreadSnapshot],
        mediaFiles: [Int64: [String: Data]],
        replacingExisting: Bool
    ) async throws {
        _ = try await perform {
            try $0.importBackup(
                snapshots: snapshots, mediaFiles: mediaFiles, replacingExisting: replacingExisting
            )
        }
    }

    func removeWithoutBlocking(threadID: Int64) async throws {
        _ = try await perform { try $0.remove(threadID: threadID) }
    }

    func clear() throws {
        guard let writer = mutationActor?.writer else { throw SavedThreadError.persistenceUnavailable }
        apply(try writer.clear())
    }

    func clearWithoutBlocking() async throws {
        _ = try await perform { try $0.clear() }
    }

    private func apply(_ result: MutationResult) {
        guard result.revision >= appliedMutationRevision else { return }
        appliedMutationRevision = result.revision
        entries = result.entries
        persistenceError = nil
    }

    nonisolated private static func backupImportPlan(
        imported: [SavedThreadSnapshot],
        existing: [SavedThreadSnapshot],
        replacingExisting: Bool
    ) throws -> BackupImportPlan {
        if replacingExisting {
            let limited = Array(imported.prefix(SavedThreadPolicy.maximumSavedThreads))
            return BackupImportPlan(
                entries: limited,
                importedThreadIDs: Set(limited.map(\.id))
            )
        }

        var valuesByID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
        var importedThreadIDs = Set<Int64>()
        for snapshot in imported {
            if let current = valuesByID[snapshot.id], current.savedAt >= snapshot.savedAt {
                continue
            }
            valuesByID[snapshot.id] = snapshot
            importedThreadIDs.insert(snapshot.id)
        }

        let limited = Array(
            try normalized(Array(valuesByID.values))
                .prefix(SavedThreadPolicy.maximumSavedThreads)
        )
        importedThreadIDs.formIntersection(limited.map(\.id))
        return BackupImportPlan(entries: limited, importedThreadIDs: importedThreadIDs)
    }

    nonisolated private static func normalized(
        _ values: [SavedThreadSnapshot]
    ) throws -> [SavedThreadSnapshot] {
        var knownIDs = Set<Int64>()
        return try values
            .map { try $0.validated() }
            .sorted {
                if $0.savedAt == $1.savedAt { return $0.id > $1.id }
                return $0.savedAt > $1.savedAt
            }
            .filter { knownIDs.insert($0.id).inserted }
    }
}

struct SavedThreadCaptureService {
    let api: any TiebaAPIService

    func capture(
        account: Account?,
        threadID: Int64,
        forumID: Int64? = nil,
        savedAt: Date = Date()
    ) async throws -> SavedThreadSnapshot {
        try Task.checkCancellation()
        var firstPage = try await loadThreadPage(
            account: account,
            threadID: threadID,
            page: 1,
            forumID: forumID
        )
        if ThreadPageMainPostPolicy.mainPost(in: firstPage) == nil {
            firstPage = try await loadThreadPage(
                account: account,
                threadID: threadID,
                page: 1,
                forumID: forumID
            )
        }
        guard firstPage.thread.id == threadID,
              firstPage.currentPage == 1,
              firstPage.totalPage > 0,
              firstPage.totalPage <= SavedThreadPolicy.maximumThreadPages,
              let mainPost = ThreadPageMainPostPolicy.mainPost(in: firstPage),
              mainPost.id > 0,
              firstPage.forum.id > 0 else {
            throw SavedThreadError.incompleteThread
        }

        var orderedPosts = [mainPost]
        var knownPostIDs = Set([mainPost.id])
        appendUnique(firstPage.posts, to: &orderedPosts, knownIDs: &knownPostIDs)

        if firstPage.totalPage > 1 {
            for pageNumber in 2...firstPage.totalPage {
                try Task.checkCancellation()
                let page = try await loadThreadPage(
                    account: account,
                    threadID: threadID,
                    page: pageNumber,
                    forumID: firstPage.forum.id
                )
                guard page.thread.id == threadID,
                      page.currentPage == pageNumber,
                      page.forum.id == 0 || page.forum.id == firstPage.forum.id,
                      page.totalPage == firstPage.totalPage else {
                    throw SavedThreadError.inconsistentPagination
                }
                appendUnique(page.posts, to: &orderedPosts, knownIDs: &knownPostIDs)
            }
        }

        orderedPosts.sort {
            if $0.floor == $1.floor { return $0.id < $1.id }
            return $0.floor < $1.floor
        }
        guard orderedPosts.first?.id == mainPost.id else {
            throw SavedThreadError.incompleteThread
        }

        var savedPosts: [SavedThreadPost] = []
        savedPosts.reserveCapacity(orderedPosts.count)
        for post in orderedPosts {
            try Task.checkCancellation()
            let subposts = try await loadAllSubposts(
                account: account,
                threadID: threadID,
                forumID: firstPage.forum.id,
                post: post
            )
            savedPosts.append(SavedThreadPost(post: post, subposts: subposts))
        }

        return try SavedThreadSnapshot(
            thread: firstPage.thread,
            forum: firstPage.forum,
            posts: savedPosts,
            savedAt: savedAt
        ).validated()
    }

    private func loadThreadPage(
        account: Account?,
        threadID: Int64,
        page: Int,
        forumID: Int64?
    ) async throws -> ThreadPage {
        try await api.threadPage(
            account: account,
            threadID: threadID,
            page: page,
            forumID: forumID,
            postID: nil,
            seeLz: false,
            sortType: .ascending
        )
    }

    private func loadAllSubposts(
        account: Account?,
        threadID: Int64,
        forumID: Int64,
        post: Post
    ) async throws -> [Subpost] {
        guard post.subpostCount > 0 || post.previewSubposts.isEmpty == false else { return [] }
        var result: [Subpost] = []
        var knownIDs = Set<UInt64>()

        for page in 1...SavedThreadPolicy.maximumSubpostPages {
            try Task.checkCancellation()
            let loaded = try await api.subposts(
                account: account,
                threadID: threadID,
                postID: post.id,
                forumID: forumID,
                page: page,
                subpostID: 0
            )
            let previousCount = result.count
            appendUnique(loaded.items, to: &result, knownIDs: &knownIDs)
            if loaded.nextPage == nil {
                guard result.count >= max(post.subpostCount, post.previewSubposts.count) else {
                    throw SavedThreadError.incompleteThread
                }
                // Preserve page order when the server has not numbered every
                // child. Sorting by ID would reorder these conversations.
                guard result.allSatisfy({ $0.floor > 0 }) else { return result }
                return result.sorted {
                    if $0.floor == $1.floor { return $0.id < $1.id }
                    return $0.floor < $1.floor
                }
            }
            guard loaded.nextPage == page + 1, result.count > previousCount else {
                throw SavedThreadError.inconsistentPagination
            }
        }
        throw SavedThreadError.tooManyPages
    }

    private func appendUnique<Element: Identifiable>(
        _ values: [Element],
        to result: inout [Element],
        knownIDs: inout Set<Element.ID>
    ) where Element.ID: Hashable {
        for value in values where knownIDs.insert(value.id).inserted {
            result.append(value)
        }
    }
}
