import Foundation
import SwiftData

// Single app-wide SwiftData container shared by every persisted store. Tests
// build their own container from `models` with an in-memory configuration.
@available(iOS 17.0, *)
enum AppModelContainer {
    struct Resolution {
        let container: ModelContainer
        let availability: PersistenceAvailability

        var isDurable: Bool {
            availability.canPersist
        }
    }

    static let models: [any PersistentModel.Type] = [
        ThreadFavoriteRecord.self,
        ThreadReadingPositionRecord.self,
        ThreadReadingPositionBackendMarkerRecord.self,
        BrowsingHistoryRecord.self,
        RecentForumRecord.self,
        SearchHistoryRecord.self,
        OrderedCollectionBackendMarkerRecord.self,
        ContentDraftRecord.self,
        ContentDraftBackendMarkerRecord.self
    ]

    // Even an in-memory container can fail (for example, an invalid schema).
    // Let each factory enter its existing unavailable state instead of trapping
    // while the application's root views are being initialized.
    private static let sharedResolution = Result {
        let schema = Schema(models)
        return try resolve(
            persistent: {
                try ModelContainer(
                    for: schema,
                    configurations: ModelConfiguration(schema: schema)
                )
            },
            fallback: {
                try ModelContainer(
                    for: schema,
                    configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
                )
            }
        )
    }

    static var shared: ModelContainer {
        get throws { try sharedResolution.get().container }
    }

    /// Resolves a durable container first and degrades to an in-memory
    /// container only when opening the on-disk store fails. The durability bit
    /// is kept alongside the container so a fallback session can import legacy
    /// values for display without deleting their only durable copy.
    static func resolve(
        persistent: () throws -> ModelContainer,
        fallback: () throws -> ModelContainer
    ) throws -> Resolution {
        do {
            return Resolution(container: try persistent(), availability: .available)
        } catch {
            PersistenceDiagnostics.report(error, operation: "open persistent model container")
            return Resolution(container: try fallback(), availability: .unavailable)
        }
    }

    static func persistenceAvailability(for container: ModelContainer) -> PersistenceAvailability {
        // A container passed in after shared initialization failed can only
        // be an explicitly injected container owned by the caller.
        guard case .success(let resolution) = sharedResolution else { return .available }
        return persistenceAvailability(for: container, resolvedSharedContainer: resolution)
    }

    static func persistenceAvailability(
        for container: ModelContainer,
        resolvedSharedContainer: Resolution
    ) -> PersistenceAvailability {
        guard container === resolvedSharedContainer.container else {
            // Explicitly injected containers are owned by their caller (tests
            // use this path) and are considered writable unless the store
            // initializer is given an unavailable override.
            return .available
        }
        return resolvedSharedContainer.availability
    }

    static func allowsLegacyCleanup(for container: ModelContainer) -> Bool {
        persistenceAvailability(for: container).canPersist
    }

    static func allowsLegacyCleanup(
        for container: ModelContainer,
        resolvedSharedContainer: Resolution
    ) -> Bool {
        persistenceAvailability(
            for: container,
            resolvedSharedContainer: resolvedSharedContainer
        ).canPersist
    }
}

// Each store persists a full snapshot of its in-memory array; sortIndex
// preserves the array order across relaunches exactly as the legacy JSON
// encoding did.
@available(iOS 17.0, *)
protocol OrderedPersistentRecord: PersistentModel {
    var sortIndex: Int { get }
}

@available(iOS 17.0, *)
@MainActor
enum PersistedRecordStore {
    static func fetchOrdered<Record: OrderedPersistentRecord>(
        _ type: Record.Type,
        in context: ModelContext
    ) throws -> [Record] {
        let records = try context.fetch(FetchDescriptor<Record>())
        return records.sorted { $0.sortIndex < $1.sortIndex }
    }

    static func fetchAll<Record: PersistentModel>(
        _ type: Record.Type,
        in context: ModelContext
    ) throws -> [Record] {
        try context.fetch(FetchDescriptor<Record>())
    }

    static func replaceAll<Record: OrderedPersistentRecord>(
        _ type: Record.Type,
        with records: [Record],
        in context: ModelContext,
        beforeSave: () throws -> Void = {}
    ) throws {
        do {
            let existing = try context.fetch(FetchDescriptor<Record>())
            for record in existing {
                context.delete(record)
            }
            for record in records {
                context.insert(record)
            }
            try beforeSave()
            try save(context)
        } catch {
            context.rollback()
            throw error
        }
    }

    /// Updates one reading-position row in place and prunes only duplicates or
    /// rows beyond the retention limit. Scrolling no longer deletes and
    /// reinserts the entire 500-row table for every visible-floor change.
    static func upsertReadingPosition(
        _ position: ThreadReadingPosition,
        limit: Int,
        in context: ModelContext
    ) throws {
        let effectiveLimit = min(
            max(limit, 0),
            LocalThreadLibraryPolicy.maximumReadingPositions
        )
        var records = try context.fetch(FetchDescriptor<ThreadReadingPositionRecord>())
        guard effectiveLimit > 0 else {
            for record in records {
                context.delete(record)
            }
            try save(context)
            return
        }

        if let existing = records.first(where: { $0.threadID == position.threadID }) {
            existing.postIDBitPattern = Int64(bitPattern: position.postID)
            existing.floor = position.floor
            existing.updatedAt = position.updatedAt
        } else {
            let inserted = ThreadReadingPositionRecord(entry: position, sortIndex: 0)
            context.insert(inserted)
            records.append(inserted)
        }

        records.sort {
            if $0.updatedAt != $1.updatedAt {
                return $0.updatedAt > $1.updatedAt
            }
            return $0.threadID < $1.threadID
        }

        var seenThreadIDs = Set<Int64>()
        var retainedCount = 0
        for record in records {
            guard seenThreadIDs.insert(record.threadID).inserted,
                  retainedCount < effectiveLimit else {
                context.delete(record)
                continue
            }
            record.sortIndex = retainedCount
            retainedCount += 1
        }
        try save(context)
    }

    static func deleteReadingPosition(
        threadID: Int64,
        in context: ModelContext
    ) throws {
        let requestedThreadID = threadID
        let records = try context.fetch(FetchDescriptor<ThreadReadingPositionRecord>(
            predicate: #Predicate { record in
                record.threadID == requestedThreadID
            }
        ))
        for record in records {
            context.delete(record)
        }
        try save(context)
    }

    static func clearThreadLibrary(
        in context: ModelContext,
        beforeSave: () throws -> Void = {}
    ) throws {
        do {
            let favorites = try context.fetch(FetchDescriptor<ThreadFavoriteRecord>())
            let positions = try context.fetch(FetchDescriptor<ThreadReadingPositionRecord>())
            for favorite in favorites {
                context.delete(favorite)
            }
            for position in positions {
                context.delete(position)
            }
            try beforeSave()
            try save(context)
        } catch {
            context.rollback()
            throw error
        }
    }

    private static func save(_ context: ModelContext) throws {
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }
}

/// Retired: thread collections live on the Baidu account now. The model stays
/// in the schema so stores written by older versions still open, and its rows
/// are deleted on first launch.
@available(iOS 17.0, *)
@Model
final class ThreadFavoriteRecord {
    var threadID: Int64
    var forumID: Int64?
    var title: String
    var authorDisplayName: String
    var forumDisplayName: String?
    var savedAt: Date
    var sortIndex: Int

    init(
        threadID: Int64 = 0,
        forumID: Int64? = nil,
        title: String = "",
        authorDisplayName: String = "",
        forumDisplayName: String? = nil,
        savedAt: Date = .distantPast,
        sortIndex: Int = 0
    ) {
        self.threadID = threadID
        self.forumID = forumID
        self.title = title
        self.authorDisplayName = authorDisplayName
        self.forumDisplayName = forumDisplayName
        self.savedAt = savedAt
        self.sortIndex = sortIndex
    }
}

@available(iOS 17.0, *)
extension ThreadFavoriteRecord: OrderedPersistentRecord {}

@available(iOS 17.0, *)
@Model
final class ThreadReadingPositionRecord {
    var threadID: Int64
    // UInt64 bit pattern; the backing store has no unsigned 64-bit column.
    var postIDBitPattern: Int64
    var floor: Int
    var updatedAt: Date
    var sortIndex: Int

    init(entry: ThreadReadingPosition, sortIndex: Int) {
        self.threadID = entry.threadID
        self.postIDBitPattern = Int64(bitPattern: entry.postID)
        self.floor = entry.floor
        self.updatedAt = entry.updatedAt
        self.sortIndex = sortIndex
    }

    var entry: ThreadReadingPosition {
        ThreadReadingPosition(
            threadID: threadID,
            postID: UInt64(bitPattern: postIDBitPattern),
            floor: floor,
            updatedAt: updatedAt
        )
    }
}

@available(iOS 17.0, *)
extension ThreadReadingPositionRecord: OrderedPersistentRecord {}

@available(iOS 17.0, *)
@Model
final class ThreadReadingPositionBackendMarkerRecord {
    var key: String
    var formatVersion: Int
    var generationID: String

    init(key: String, formatVersion: Int, generationID: String) {
        self.key = key
        self.formatVersion = formatVersion
        self.generationID = generationID
    }
}

@available(iOS 17.0, *)
@Model
final class BrowsingHistoryRecord {
    var threadID: Int64
    var forumID: Int64?
    var title: String
    var authorDisplayName: String
    var forumDisplayName: String?
    var visitedAt: Date
    var sortIndex: Int

    init(entry: BrowsingHistoryEntry, sortIndex: Int) {
        self.threadID = entry.threadID
        self.forumID = entry.forumID
        self.title = entry.title
        self.authorDisplayName = entry.authorDisplayName
        self.forumDisplayName = entry.forumDisplayName
        self.visitedAt = entry.visitedAt
        self.sortIndex = sortIndex
    }

    var entry: BrowsingHistoryEntry {
        BrowsingHistoryEntry(
            threadID: threadID,
            forumID: forumID,
            title: title,
            authorDisplayName: authorDisplayName,
            forumDisplayName: forumDisplayName,
            visitedAt: visitedAt
        )
    }
}

@available(iOS 17.0, *)
extension BrowsingHistoryRecord: OrderedPersistentRecord {}

@available(iOS 17.0, *)
@Model
final class RecentForumRecord {
    var name: String
    var displayName: String
    var avatarURL: URL?
    var updatedAt: Date
    var sortIndex: Int

    init(entry: RecentForum, sortIndex: Int) {
        self.name = entry.name
        self.displayName = entry.displayName
        self.avatarURL = entry.avatarURL
        self.updatedAt = entry.updatedAt
        self.sortIndex = sortIndex
    }

    var entry: RecentForum {
        RecentForum(
            name: name,
            displayName: displayName,
            avatarURL: avatarURL,
            updatedAt: updatedAt
        )
    }
}

@available(iOS 17.0, *)
extension RecentForumRecord: OrderedPersistentRecord {}

@available(iOS 17.0, *)
@Model
final class SearchHistoryRecord {
    var keyword: String
    var sortIndex: Int

    init(keyword: String, sortIndex: Int) {
        self.keyword = keyword
        self.sortIndex = sortIndex
    }
}

@available(iOS 17.0, *)
extension SearchHistoryRecord: OrderedPersistentRecord {}

@available(iOS 17.0, *)
@Model
final class ContentDraftRecord {
    var accountID: String
    var targetKey: String
    var targetData: Data
    var title: String
    var body: String
    @Attribute(.externalStorage) var imagesBlob: Data
    // Optional so existing stores can migrate without materializing external
    // attachment blobs. Legacy rows are backfilled off the main actor.
    var imagesByteCount: Int?
    // Identify saves even when the editor reuses a timestamp and replaces
    // an attachment with another of the same size. Existing rows start at nil.
    var saveID: UUID?
    var updatedAt: Date

    init(
        accountID: String,
        targetKey: String,
        targetData: Data,
        title: String,
        body: String,
        imagesBlob: Data,
        imagesByteCount: Int? = nil,
        updatedAt: Date
    ) {
        self.accountID = accountID
        self.targetKey = targetKey
        self.targetData = targetData
        self.title = title
        self.body = body
        self.imagesBlob = imagesBlob
        self.imagesByteCount = imagesByteCount ?? imagesBlob.count
        self.saveID = UUID()
        self.updatedAt = updatedAt
    }
}

@available(iOS 17.0, *)
@Model
final class ContentDraftBackendMarkerRecord {
    var key: String
    var formatVersion: Int
    var generationID: String

    init(key: String, formatVersion: Int, generationID: String) {
        self.key = key
        self.formatVersion = formatVersion
        self.generationID = generationID
    }
}
